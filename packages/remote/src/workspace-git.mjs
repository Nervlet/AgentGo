import fs from 'node:fs';
import path from 'node:path';
import {spawn} from 'node:child_process';
import {createHash, randomUUID} from 'node:crypto';
import {canonicalCwd} from './paths.mjs';
import {fail} from './errors.mjs';

export function command(file, args, cwd, {signal, timeout=30000, env={}, input}={}) {
  return new Promise((resolve,reject)=>{
    signal?.throwIfAborted();
    const child=spawn(file,args,{cwd,detached:true,stdio:['pipe','pipe','pipe'],
      env:{...process.env,GIT_TERMINAL_PROMPT:'0',LC_ALL:'C',...env}});
    const stdout=[],stderr=[];let size=0,failure;
    function killGroup(){try{if(child.pid)process.kill(-child.pid,'SIGKILL');}catch{try{child.kill('SIGKILL');}catch{}}}
    function failCommand(message,code){if(!failure){failure=Object.assign(new Error(message),{code});killGroup();}}
    const abort=()=>failCommand('Command aborted','ABORT_ERR');
    const timer=setTimeout(()=>failCommand('Command timed out','ETIMEDOUT'),timeout);timer.unref?.();
    signal?.addEventListener('abort',abort,{once:true});
    if(signal?.aborted)abort();
    const collect=target=>data=>{size+=data.length;if(size>2*1024*1024)failCommand('Command output exceeded limit','ERR_CHILD_PROCESS_STDIO_MAXBUFFER');else target.push(data);};
    child.stdout.on('data',collect(stdout));child.stderr.on('data',collect(stderr));
    child.on('error',error=>{failure=error;});
    child.on('close',(code,killedBy)=>{
      clearTimeout(timer);signal?.removeEventListener('abort',abort);
      const out=Buffer.concat(stdout).toString('utf8'),err=Buffer.concat(stderr).toString('utf8');
      if(failure||code!==0){const error=failure??Object.assign(new Error('Command failed'),{code,signal:killedBy});error.output=(err||out||error.message).slice(-12000);reject(error);}
      else resolve(out);
    });
    child.stdin.on('error',()=>{});child.stdin.end(input);
  });
}
export const git=(cwd,args,options)=>command('git',['-c','core.quotePath=false',...args],cwd,options);
export const gitIdentity={GIT_AUTHOR_NAME:'AgentGo',GIT_AUTHOR_EMAIL:'agentgo@localhost',GIT_COMMITTER_NAME:'AgentGo',GIT_COMMITTER_EMAIL:'agentgo@localhost'};
export const inside=(root,cwd)=>cwd===root||cwd.startsWith(root+path.sep);
export const digest=value=>createHash('sha256').update(value).digest('hex');
export function atomicJson(file,value){
  const pending=file+'.'+randomUUID()+'.tmp';
  const fd=fs.openSync(pending,'wx',0o600);
  try{fs.writeFileSync(fd,JSON.stringify(value));fs.fsyncSync(fd);}finally{fs.closeSync(fd);}
  fs.renameSync(pending,file);
  const dir=fs.openSync(path.dirname(file),'r');try{fs.fsyncSync(dir);}finally{fs.closeSync(dir);}
}
export async function inspectWorkspace(value){
  const cwd=canonicalCwd(value);
  let root;
  try{root=(await git(cwd,['rev-parse','--show-toplevel'])).trim();}
  catch(error){
    // Missing Git, permissions and damaged repositories are not a non-Git folder.
    if(!error.output?.includes('not a git repository'))throw error;
    return {cwd,git:false,root:cwd,branch:'',head:'',dirty:false};
  }
  const branch=await git(cwd,['symbolic-ref','--quiet','--short','HEAD']).then(s=>s.trim(),()=> '');
  const head=await git(cwd,['rev-parse','--verify','HEAD']).then(s=>s.trim(),()=> '');
  return {cwd,git:true,root:fs.realpathSync(root),branch,head,
    dirty:!!(await git(cwd,['status','--porcelain=v1','--untracked-files=normal'])).trim()};
}

// The selected files and ignore rules are reviewed before this method is called.
// There is deliberately no "git add -A" or automatic first commit in an existing directory.
export async function initializeWorkspace(value,{files,ignoreText,revision}={}){
  const preview=await initializationPreview(value,ignoreText);
  if(preview.revision!==revision)fail('WORKSPACE_CHANGED','目录文件或忽略规则已变化，请刷新后确认');
  if(!Array.isArray(files)||!files.length||files.length>1000||files.some(file=>typeof file!=='string'||!preview.files.includes(file)))
    fail('INVALID_ARGUMENT','请选择预览中的项目文件');
  const cwd=preview.cwd;
  if((await inspectWorkspace(cwd)).git)fail('WORKSPACE_CHANGED','目录已经属于 Git 仓库，请刷新');
  // An interrupted initialization leaves the repository and its index inspectable.
  await git(cwd,['init','--initial-branch=main']);
  if(typeof ignoreText==='string'){
    const file=path.join(cwd,'.gitignore');
    const fd=fs.openSync(file,fs.constants.O_WRONLY|fs.constants.O_CREAT|fs.constants.O_TRUNC|fs.constants.O_NOFOLLOW,0o600);
    try{fs.writeFileSync(fd,ignoreText);}finally{fs.closeSync(fd);}
  }
  const selected=[...new Set([...files,...(ignoreText!==undefined?['.gitignore']:[])])];
  await git(cwd,['--literal-pathspecs','add','--',...selected]);
  await git(cwd,['diff','--cached','--check']);
  await git(cwd,['-c','commit.gpgSign=false','commit','-m','Initialize project'],{env:gitIdentity});
  return inspectWorkspace(cwd);
}

export async function initializationPreview(value,ignoreText){
  const info=await inspectWorkspace(value);
  if(info.git)fail('WORKSPACE_GIT_EXISTS',info.head?'目录已经由 Git 管理':'请先在现有仓库中建立首次提交');
  const ignore=path.join(info.cwd,'.gitignore');
  if(fs.existsSync(ignore)&&!fs.lstatSync(ignore).isFile())fail('WORKSPACE_IGNORE','忽略规则必须是普通文件');
  if(ignoreText===undefined)ignoreText=fs.existsSync(ignore)?fs.readFileSync(ignore,'utf8'):'.env\n.env.*\nnode_modules/\nbuild/\ndist/\n.cache/\n*.log\n*.pem\n*.key\n.DS_Store\n';
  if(typeof ignoreText!=='string'||Buffer.byteLength(ignoreText)>32000)fail('INVALID_ARGUMENT','忽略规则过长');
  // A temporary bare repository lets Git apply the reviewed rules without initializing the user's directory.
  const temporary=fs.mkdtempSync(path.join((await import('node:os')).tmpdir(),'agentgo-git-preview-'));
  try{
    await git(temporary,['init','--bare']);
    fs.writeFileSync(path.join(temporary,'info','exclude'),ignoreText);
    const output=await git(info.cwd,['--git-dir='+temporary,'--work-tree='+info.cwd,'ls-files','--others','--exclude-from='+path.join(temporary,'info','exclude'),'-z']);
    const files=output.split('\0').filter(Boolean).filter(file=>file!=='.gitignore');
    if(files.length>1000)fail('WORKSPACE_TOO_LARGE','待纳入文件超过 1000 个，请先补充忽略规则');
    const states=[];
    for(const file of files){
      const absolute=path.join(info.cwd,file),s=fs.lstatSync(absolute);
      if(!s.isFile()&&!s.isSymbolicLink())fail('WORKSPACE_NESTED_REPO','请先排除嵌套仓库目录');
      const hash=createHash('sha256');
      if(s.isSymbolicLink())hash.update(fs.readlinkSync(absolute));
      else for await(const chunk of fs.createReadStream(absolute))hash.update(chunk);
      states.push([file,s.size,s.mtimeMs,s.mode,hash.digest('hex')]);
    }
    return {cwd:info.cwd,files,ignoreText,revision:digest(JSON.stringify([states,ignoreText]))};
  }finally{fs.rmSync(temporary,{recursive:true,force:true});}
}

// Shared by stable/dev daemons. Publish complete ownership atomically and serialize stale reclamation.
export function tryGitLock(file){
  const owner={pid:process.pid,nonce:randomUUID()},claim=file+'.'+owner.nonce;
  fs.writeFileSync(claim,JSON.stringify(owner),{mode:0o600,flag:'wx'});
  const claimLock=()=>{try{fs.linkSync(claim,file);return true;}catch(error){if(error.code!=='EEXIST')throw error;return false;}};
  try{
    let acquired=claimLock();
    if(!acquired){
      const reaper=file+'.reaper';
      try{fs.linkSync(claim,reaper);}catch(error){if(error.code==='EEXIST')return undefined;throw error;}
      try{
        let previous;try{previous=JSON.parse(fs.readFileSync(file,'utf8'));}catch(error){if(error.code!=='ENOENT')return undefined;}
        if(previous){
          if(!Number.isInteger(previous.pid)||previous.pid<1)return undefined;
          try{process.kill(previous.pid,0);return undefined;}catch(error){if(error.code!=='ESRCH')return undefined;}
          fs.unlinkSync(file);
        }
        acquired=claimLock();
      }finally{fs.unlinkSync(reaper);}
    }
    if(!acquired)return undefined;
    return ()=>{try{if(JSON.parse(fs.readFileSync(file,'utf8')).nonce===owner.nonce)fs.unlinkSync(file);}catch{}};
  }finally{fs.unlinkSync(claim);}
}
