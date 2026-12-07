import test from 'node:test';
import assert from 'node:assert/strict';
import { mkdtemp, readFile, writeFile, mkdir, rm, symlink, stat, realpath, truncate } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { execFile, spawn } from 'node:child_process';
import { promisify } from 'node:util';
import { loadEts } from '../helpers/ets-loader.mjs';
import { zh } from '../helpers/localization.mjs';
const exec = promisify(execFile);
class Decoder { static create(){return new Decoder();} decodeToString(bytes){return new TextDecoder().decode(bytes);} }
class Encoder { encodeInto(text){return new TextEncoder().encode(text);} }
const util = {TextDecoder:Decoder,TextEncoder:Encoder,Base64Helper:class {encodeToStringSync(bytes){return Buffer.from(bytes).toString('base64');}decodeSync(text){return new Uint8Array(Buffer.from(text,'base64'));}}};
const models = loadEts('entry/src/main/ets/features/workspace/model/WorkspaceModels.ets');
const api = loadEts('entry/src/main/ets/features/workspace/service/WorkspaceService.ets',{'@kit.ArkTS':{util},'../model/WorkspaceModels':models,
  '../../../core/workspace/WorkspaceBranches': loadEts('entry/src/main/ets/core/workspace/WorkspaceBranches.ets') });
const {WorkspaceController} = loadEts('entry/src/main/ets/features/workspace/service/WorkspaceController.ets',{'../model/WorkspaceModels':models});
const {SshCommandSession} = loadEts('entry/src/main/ets/core/ssh/SshCommandSession.ets',{'@kit.ArkTS':{util}},{setTimeout,clearTimeout});
const runner = {async run(command){try{const r=await exec('/bin/sh',['-c',command],{maxBuffer:4*1024*1024});return {...r,exitCode:0};}catch(e){return{stdout:e.stdout,stderr:e.stderr||e.stdout,exitCode:e.code};}}};
async function fixture(t){const dir=await mkdtemp(join(tmpdir(),'nervlet-tools-'));t.after(()=>rm(dir,{recursive:true,force:true}));return dir;}
async function git(dir,...args){return (await exec('/usr/bin/git',['-c','core.hooksPath=/dev/null',...args],{cwd:dir,env:{...process.env,GIT_CONFIG_GLOBAL:'/dev/null',GIT_CONFIG_NOSYSTEM:'1'}})).stdout.trim();}
async function repo(t){const dir=await fixture(t);await git(dir,'init','-b','main','--template=');await git(dir,'config','user.name','Test');await git(dir,'config','user.email','test@example.invalid');return dir;}
async function commit(dir,message){await git(dir,'add','--all');await git(dir,'commit','-m',message);return git(dir,'rev-parse','HEAD');}
const plain = value=>JSON.parse(JSON.stringify(value));
test('remote folder creation creates a single literal child and never replaces existing entries', async t => {
 const dir = await realpath(await fixture(t));
 const service = new api.WorkspaceService(runner, '/');
 const name = "-中文 dir's \$(literal)";
 assert.equal(await service.createDirectory(dir, name), join(dir, name));
 assert.equal((await stat(join(dir, name))).isDirectory(), true);
 assert.equal((await service.directories(dir, 10)).entries[0].name, name);
 await assert.rejects(service.createDirectory(dir, name), /同名/);
 await writeFile(join(dir, 'existing'), 'keep');
 await symlink('missing-target', join(dir, 'link'));
 for (const collision of ['existing', 'link']) await assert.rejects(service.createDirectory(dir, collision), /同名/);
 for (const invalid of ['', ' ', '.', '..', 'x/y', '/absolute', 'one\nline']) {
  await assert.rejects(service.createDirectory(dir, invalid), /文件夹名称/);
 }
 await assert.rejects(service.createDirectory('~', 'project'));
 await assert.rejects(service.createDirectory(join(dir, 'missing'), 'project'));
 await assert.rejects(stat(join(dir, 'x')));
 assert.equal(await readFile(join(dir, 'existing'), 'utf8'), 'keep');
});

test('document assets and clicked file links stay in the workspace, including on retry', async t => {
 const parent=await fixture(t), root=join(parent,'project'), other=join(parent,'project-other');
 await mkdir(root); await mkdir(other); await mkdir(join(root,'docs'));
 const image=Buffer.from([137,80,78,71,13,10,26,10,0,1,2]);
 await writeFile(join(root,'docs','logo.png'),image);
 await writeFile(join(root,'docs','hello.md'),'# Heading');
 await writeFile(join(other,'private.png'),image);
 await symlink(other,join(root,'linked-dir'));
 await symlink(join(other,'private.png'),join(root,'linked-file.png'));
 const service=new api.WorkspaceService(runner,root);
 assert.deepEqual(Buffer.from(await service.documentImage('docs/logo.png',24)),image);
 assert.equal(await service.documentImage('docs/logo.png',8),undefined);
 for(const path of ['linked-dir/private.png','linked-file.png','../project-other/private.png','/etc/passwd']) {
  await assert.rejects(service.documentImage(path,24));
  await assert.rejects(service.file(path,false,()=>true,true));
 }
 const calls=[];
 const controller=new WorkspaceController({async file(path,_images,_current,confined){
   calls.push({path,confined});return service.file(path,false,()=>true,confined);
 }});
 await controller.openFile('docs/hello.md',true,'heading');
 assert.equal(controller.view.file.text,'# Heading');
 assert.equal(controller.view.fileAnchor,'heading');
 const settled=new Promise(resolve=>{
  const unsubscribe=controller.subscribe(view=>{
   if(calls.length===2&&!view.fileLoading){unsubscribe();resolve();}
  });
 });
 controller.reloadFile();await settled;
 assert.deepEqual(calls,[{path:'docs/hello.md',confined:true},{path:'docs/hello.md',confined:true}]);
 assert.equal(controller.view.fileAnchor,'heading');
 controller.closeFile();assert.equal(controller.view.fileAnchor,'');
});

test('branch menu lists local and remote branches and safely switches an exact local ref', async t => {
 const dir=await repo(t);await writeFile(join(dir,'base'),'main');const hash=await commit(dir,'base');
 const hostile="feature/quote'$(touch-SENTINEL)";await git(dir,'branch',hostile);await git(dir,'update-ref','refs/remotes/origin/remote',hash);
 await git(dir,'symbolic-ref','refs/remotes/origin/HEAD','refs/remotes/origin/remote');
 const service=new api.WorkspaceService(runner,dir),choices=await service.branches();
 assert.equal(choices.currentRef,'refs/heads/main');assert.equal(choices.head,hash);
 assert(choices.branches.some(branch=>branch.name===hostile&&!branch.remote));assert(choices.branches.some(branch=>branch.name==='origin/remote'&&branch.remote));
 assert(!choices.branches.some(branch=>branch.ref.endsWith('/HEAD')));
 await service.switchBranch('refs/heads/'+hostile,choices.currentRef,choices.head);assert.equal((await service.context()).branch,hostile);
 await assert.rejects(stat(join(dir,'SENTINEL')));await assert.rejects(service.switchBranch('refs/tags/invalid','',''),/无效/);
});
test('branch switching rejects stale checkout, tracked changes, untracked files and ignored file collisions without losing them', async t => {
 const dir=await repo(t);await writeFile(join(dir,'base'),'main');await commit(dir,'base');await git(dir,'checkout','-b','feature');
 await writeFile(join(dir,'ignored'),'branch content');await commit(dir,'feature');await git(dir,'checkout','main');
 await writeFile(join(dir,'.gitignore'),'ignored\n');await commit(dir,'ignore');
 const service=new api.WorkspaceService(runner,dir);let choices=await service.branches();
 await assert.rejects(service.switchBranch('refs/heads/feature',choices.currentRef,'old-head'),/变化/);
 await writeFile(join(dir,'base'),'local changes');await assert.rejects(service.switchBranch('refs/heads/feature',choices.currentRef,choices.head),/未提交/);
 assert.equal((await exec('/bin/cat',[join(dir,'base')])).stdout,'local changes');await git(dir,'restore','base');
 await writeFile(join(dir,'new-file'),'untracked');await assert.rejects(service.switchBranch('refs/heads/feature',choices.currentRef,choices.head),/未提交/);await rm(join(dir,'new-file'));
 await writeFile(join(dir,'ignored'),'keep ignored');await assert.rejects(service.switchBranch('refs/heads/feature',choices.currentRef,choices.head));
 assert.equal((await service.context()).branch,'main');assert.equal((await exec('/bin/cat',[join(dir,'ignored')])).stdout,'keep ignored');
 await rm(join(dir,'ignored'));await service.switchBranch('refs/heads/feature',choices.currentRef,choices.head);assert.equal((await service.context()).branch,'feature');
 await assert.rejects(service.switchBranch('refs/heads/main',choices.currentRef,choices.head),/变化/);
});
test('remote branch selection creates a tracking branch without fetching or resetting an existing branch', async t => {
 const source=await repo(t);await writeFile(join(source,'base'),'main');await commit(source,'main');await git(source,'branch','feature');
 const parent=await fixture(t),dir=join(parent,'clone');await git(parent,'clone',source,dir);
 const service=new api.WorkspaceService(runner,dir);let choices=await service.branches();
 await service.switchBranch('refs/remotes/origin/feature',choices.currentRef,choices.head);
 assert.equal((await service.context()).branch,'feature');assert.equal(await git(dir,'rev-parse','--abbrev-ref','@{upstream}'),'origin/feature');
 choices=await service.branches();await service.switchBranch('refs/heads/main',choices.currentRef,choices.head);choices=await service.branches();
 await assert.rejects(service.switchBranch('refs/remotes/origin/feature',choices.currentRef,choices.head));assert.equal((await service.context()).branch,'main');
});
test('switching branch refreshes existing workspace views and rejects duplicate mutations', async () => {
 let finish;const calls=[];const service={switchBranch:()=>new Promise(resolve=>{finish=resolve;}),context:async()=>({branch:'feature',directory:'/repo'})};
 const c=new WorkspaceController(service);c.view.directoryLoaded=true;c.view.changesLoaded=true;c.view.historyLoaded=true;c.view.filePath='src/file';
 c.list=()=>calls.push('files');c.status=()=>calls.push('diff');c.history=()=>calls.push('history');c.openFile=path=>calls.push(path);
 const pending=c.switchBranch('refs/heads/feature','refs/heads/main','hash');await assert.rejects(c.switchBranch('same','',''),/正在切换/);
 finish();await pending;assert.equal(c.view.branch,'feature');assert.deepEqual(calls,['files','src/file','diff','history']);
});
test('checkout restarts first-time workspace reads that were still loading and ignores their stale results', async () => {
 let finishOld;const pendingOld=new Promise(resolve=>{finishOld=resolve;});let directoryReads=0,historyReads=0;
 const service={switchBranch:async()=>{},context:async()=>({branch:'feature',directory:'/repo'}),
   list:async()=>++directoryReads===1?pendingOld:{path:'/repo',entries:[{name:'new'}],more:false},
   history:async()=>({root:'/repo',refs:[],commits:[],more:false,snapshot:String(++historyReads)})};
 const c=new WorkspaceController(service);const old=c.list();c.view.historyLoading=true;
 await c.switchBranch('refs/heads/feature','refs/heads/main','hash');await Promise.resolve();
 finishOld({path:'/repo',entries:[{name:'old'}],more:false});await old;
 assert.equal(directoryReads,2);assert.equal(c.view.entries[0].name,'new');assert.equal(c.view.directoryLoaded,true);
 assert.equal(historyReads,1);assert.equal(c.view.historyLoaded,true);
});
test('breadcrumbs retain the project root and exact clickable paths at every depth',()=>{
 const path="Desktop/中文 ' 目录/line\nbreak",crumbs=models.workspaceBreadcrumbs('/home/test/',path,'');
 assert.deepEqual(plain(crumbs),[
  {label:'/home/test',path:'',file:false},{label:'Desktop',path:'Desktop',file:false},
  {label:"中文 ' 目录",path:"Desktop/中文 ' 目录",file:false},
  {label:'line↵break',path,file:false}
 ]);
 assert.deepEqual(plain(models.workspaceBreadcrumbs('/srv/project','')),[{label:'/srv/project',path:'',file:false}]);
 const preview=models.workspaceBreadcrumbs('/home/test',path,path+'/notes.md');
 assert.equal(preview.at(-1).label,'notes.md');assert.equal(preview.at(-1).file,true);
 assert.equal(preview.at(-2).path,path,'the containing directory remains clickable in preview');
});
test('jumping to an ancestor updates path immediately and ignores a late deeper listing',async()=>{
 const requests=new Map(),c=new WorkspaceController({list(path){return new Promise(resolve=>requests.set(path,resolve));}});
 const deeper=c.list('Desktop/asr/voiceprint');
 assert.equal(c.view.path,'Desktop/asr/voiceprint');
 c.view.filePath='Desktop/asr/voiceprint/notes.md';
 const ancestor=c.list('Desktop');
 assert.equal(c.view.path,'Desktop');assert.equal(c.view.filePath,'');
 requests.get('Desktop')({path:'/home/test/Desktop',entries:[{name:'asr',path:'Desktop/asr',kind:'directory'}],more:false});await ancestor;
 requests.get('Desktop/asr/voiceprint')({path:'/home/test/Desktop/asr/voiceprint',entries:[],more:false});await deeper;
 assert.equal(c.view.path,'Desktop');assert.equal(c.view.entries[0].name,'asr');assert.equal(c.view.rootPath,'/home/test');
 const home=c.list('');requests.get('')({path:'/home/test',entries:[],more:false});await home;
 assert.equal(c.view.path,'');assert.equal(c.back('tree'),false);assert.equal(c.view.rootPath,'/home/test');
});
test('directory reads preserve quotes, Chinese, newlines, dotfiles and literal shell syntax',async t=>{
 const dir=await fixture(t),folder="子目录 ' 空间",name="-$(touch SENTINEL)\n'代码.ts";
 await mkdir(join(dir,folder));await writeFile(join(dir,folder,name),'const 答案 = 42;\n');await writeFile(join(dir,'.hidden'),'ok');
 const service=new api.WorkspaceService(runner,dir),listing=await service.list('',500);
 assert.equal(listing.entries[0].kind,'directory');assert(listing.entries.some(e=>e.name==='.hidden'));
 assert.equal((await service.list(folder,500)).entries[0].name,name);
 const file=await service.file(folder+'/'+name);assert.equal(file.text,'const 答案 = 42;\n');assert.equal(file.binary,false);
 await assert.rejects(stat(join(dir,'SENTINEL')));assert.throws(()=>api.relativePath('../outside'),/无效/);
});
test('listing, binary, large and empty previews report boundaries',async t=>{
 const dir=await fixture(t);for(let i=0;i<5;i++)await writeFile(join(dir,'f'+i),'');
 const service=new api.WorkspaceService(runner,dir);assert.equal((await service.list('',2)).more,true);
 await writeFile(join(dir,'binary'),Buffer.from([0,255,30,17]));assert.equal((await service.file('binary')).binary,true);
 await writeFile(join(dir,'large'),'a'.repeat(80000));const large=await service.file('large');assert.equal(large.truncated,true);assert.equal(large.text.length,65536);
 assert.equal((await service.file('f0')).text,'');await symlink('missing',join(dir,'broken'));assert((await service.list('',50)).entries.some(e=>e.name==='broken'));
 await assert.rejects(service.file('broken'),/普通文件/);await assert.rejects(service.file('missing'),/普通文件/);
});
test('nonrepo and empty repository have distinct outcomes',async t=>{
 const dir=await fixture(t);await assert.rejects(new api.WorkspaceService(runner,dir).status(),/不属于 Git/);
 const empty=await repo(t),service=new api.WorkspaceService(runner,empty);assert.equal((await service.status()).changes.length,0);assert.equal((await service.history(40,'')).commits.length,0);
});
test('staged, unstaged, renamed and untracked changes use literal paths and real patches',async t=>{
 const dir=await repo(t);await writeFile(join(dir,'base.ts'),'const a = 1;\n');await writeFile(join(dir,'old name'),'rename\n');await mkdir(join(dir,'sub'));await commit(dir,'initial');
 await writeFile(join(dir,'base.ts'),'const a = 2;\n');await git(dir,'add','base.ts');await writeFile(join(dir,'base.ts'),'const a = 3;\n');await git(dir,'mv','old name','new name');
 const hostile=':(glob)*.txt';await writeFile(join(dir,hostile),'literal new file\n');await writeFile(join(dir,'other.txt'),'unrelated\n');
 const service=new api.WorkspaceService(runner,join(dir,'sub')),status=await service.status();assert.equal(status.root.replace(/^\/private\//,'/'),dir.replace(/^\/private\//,'/'));assert.equal(status.branch,'main');
 assert.equal(status.changes.filter(c=>c.path==='base.ts').length,2);
 const staged=status.changes.find(c=>c.path==='base.ts'&&c.scope==='staged'),working=status.changes.find(c=>c.path==='base.ts'&&c.scope==='working');
 assert.match(await service.diff(staged),/\+const a = 2/);assert.match(await service.diff(working),/\+const a = 3/);
 const renamed=status.changes.find(c=>c.status==='R');assert.equal(renamed.previousPath,'old name');assert.equal(renamed.path,'new name');assert.match(await service.diff(renamed),/rename to new name/);
 const patch=await service.diff(status.changes.find(c=>c.path===hostile));assert.match(patch,/literal new file/);assert.doesNotMatch(patch,/unrelated/);
 const all=await service.status('uncommitted');
 assert.equal(all.changes.filter(c=>c.path==='base.ts').length,1);
 assert.match(await service.diff(all.changes.find(c=>c.path==='base.ts')),/-const a = 1;\n\+const a = 3;/);
 assert.ok(all.changes.some(c=>c.path===hostile&&c.scope==='untracked'));
 const index=await service.status('staged'),work=await service.status('unstaged');
 assert.ok(index.changes.every(c=>c.scope==='staged'));
 assert.ok(work.changes.every(c=>c.scope==='working'||c.scope==='untracked'));
 await writeFile(join(dir,'base.ts'),'const a = 1;\n');
 assert.ok(!(await service.status('uncommitted')).changes.some(c=>c.path==='base.ts'),'reverting a staged change in the working tree has no net difference');
});
test('uncommitted scope works before the first commit without changing the Git index',async t=>{
 const dir=await repo(t);await writeFile(join(dir,'first.txt'),'staged\n');await git(dir,'add','first.txt');
 await writeFile(join(dir,'first.txt'),'working\n');await writeFile(join(dir,'new.txt'),'new\n');
 const service=new api.WorkspaceService(runner,dir),status=await service.status('uncommitted');
 assert.equal(status.changes.length,2);assert.match(await service.diff(status.changes.find(c=>c.path==='first.txt')),/\+working/);
 assert.match(await git(dir,'show',':first.txt'),/staged/);
});
test('turn scope pins its session and user entry, preserves selected paths and discards late scope results',async()=>{
 const calls=[],service={status:async scope=>({root:'/repo',branch:'main',changes:scope==='staged'?[]:[{id:'uncommitted:a',path:'a',previousPath:'',status:'M',scope:'uncommitted'}]}),diff:async()=>'+workspace'};
 const c=new WorkspaceController(service);let release;
 c.setTurnContext('session',async(id,path)=>{calls.push([id,path]);return {turnId:id||'latest',root:'/repo',state:'completed',files:[{path:'a',previousPath:'',status:'M',added:1,removed:1,binary:false}],patch:'@@ -1 +1 @@\n-before\n+turn'};});
 await c.openTurn('older-user','a');await Promise.resolve();
 assert.equal(c.view.diffScope,'current_turn');assert.equal(c.view.turnId,'older-user');assert.equal(c.view.change.path,'a');
 assert.ok(c.view.diff.some(line=>line.text==='+turn'));
 await c.selectDiffScope('staged');assert.equal(c.view.change.path,'a');assert.equal(c.view.change.status,'');
 await c.selectDiffScope('current_turn');await Promise.resolve();assert.equal(c.view.turnId,'older-user');
 assert.ok(calls.every(([id])=>id==='older-user'));
 c.setTurnContext('session',async()=>new Promise(resolve=>release=resolve));const late=c.status();
 await c.selectDiffScope('uncommitted');release({turnId:'older-user',root:'/old',state:'completed',files:[]});await late;
 assert.equal(c.view.repository,'/repo');assert.equal(c.view.diffScope,'uncommitted');
 c.setTurnContext('other-session',async()=>({turnId:'other-user',root:'/other',state:'completed',files:[]}));
 await c.selectDiffScope('current_turn');assert.equal(c.view.turnId,'other-user');assert.equal(c.view.repository,'/other');
});
test('history retains merges, refs, pagination and commit-specific patches',async t=>{
 const dir=await repo(t);await writeFile(join(dir,'base'),'root\n');const rootHash=await commit(dir,'root');await git(dir,'checkout','-b','feature');await writeFile(join(dir,'feature'),'branch\n');const featureHash=await commit(dir,'feature work');
 await git(dir,'checkout','main');await writeFile(join(dir,'main'),'main\n');await commit(dir,'main work');await git(dir,'merge','--no-ff','feature','-m','merge feature');
 const service=new api.WorkspaceService(runner,dir),history=await service.history(40,'');assert.equal(history.commits.length,4);assert.equal(history.commits[0].parents.length,2);assert(history.refs.includes('refs/heads/feature'));
 assert.equal((await service.history(2,'')).more,true);assert.equal((await service.history(40,'refs/heads/feature')).commits[0].hash,featureHash);
 const graph=models.buildGitGraph(history.commits);assert(graph.some(r=>r.lanes===2));assert.equal(graph[0].edges.filter(e=>!e.upper).length,2);
 const files=await service.commitFiles(history.commits[0]);assert.deepEqual(plain(files.map(f=>f.path)),['feature']);assert.match(await service.diff(files[0],history.commits[0]),/\+branch/);
 const initial=history.commits.find(c=>c.hash===rootHash),initialFiles=await service.commitFiles(initial);assert.equal(initialFiles[0].path,'base');assert.match(await service.diff(initialFiles[0],initial),/\+root/);
});
test('conflicts and hunk line numbers retain semantics',()=>{
 assert.equal(models.parseStatus('UU a.ts\0AA new.ts\0')[0].status,'U');
 const lines=models.parseDiff('@@ -3,2 +3,2 @@\n-old\n+new\n same');assert.deepEqual(plain(lines.slice(1).map(l=>[l.kind,l.oldLine,l.newLine])),[['delete','3',''],['add','','3'],['context','4','4']]);
});
test('late file/commit results cannot overwrite newer selections or reopen closed previews',async()=>{
 const files=new Map(),commits=new Map(),service={file(path){return new Promise(r=>files.set(path,r));},commitFiles(c){return new Promise(r=>commits.set(c.hash,r));}};
 const c=new WorkspaceController(service),a=c.openFile('a'),b=c.openFile('b');files.get('b')({path:'b',text:'B'});await b;files.get('a')({path:'a',text:'A'});await a;assert.equal(c.view.file.text,'B');
 const pending=c.openFile('c');c.closeFile();files.get('c')({path:'c',text:'C'});await pending;assert.equal(c.view.filePath,'');assert.equal(c.view.file,undefined);
 const first=c.openCommit({hash:'a'}),second=c.openCommit({hash:'b'});commits.get('b')([{path:'B'}]);await second;commits.get('a')([{path:'A'}]);await first;assert.equal(c.view.commitFiles[0].path,'B');
});
test('one persistent shell handles NUL/Unicode output, failed commands and subsequent reads',async t=>{
 let opened=0,child;
 const session=new SshCommandSession({},(onState,onData)=>{
   let resolve;const done=new Promise(r=>resolve=r);
   return {ready:Promise.resolve(),done,async open(_host,command){opened++;child=spawn('/bin/sh',['-c',command]);child.stdout.on('data',data=>onData(data.toString()));child.on('exit',code=>resolve({exitCode:code,stdout:'',stderr:''}));onState({phase:'ready'});},async send(text){child.stdin.write(text);},close(){child.kill();}};
 });t.after(()=>session.close());
 const results=await Promise.all([session.run("printf '你好\\000line\\n'"),session.run('printf failure; exit 7'),session.run('printf next')]);
 assert.equal(opened,1);assert.equal(results[0].stdout,'你好\0line\n');assert.equal(results[1].exitCode,7);assert.equal(results[1].stderr,'failure');assert.equal(results[2].stdout,'next');
});
test('cancel before queued work starts does not reopen a connection',async()=>{
 let created=0;const session=new SshCommandSession({},()=>{created++;throw Error('unexpected');});const pending=session.run('printf hello');session.close();await assert.rejects(pending,/取消/);assert.equal(created,0);
});

test('history pages advance the offset without dropping earlier commits',async()=>{
 const calls=[],make=hash=>({hash,parents:[],author:'a',timestamp:0,refs:'',subject:hash});
 const service={async history(limit,ref,offset){calls.push({limit,ref,offset});return{root:'/r',refs:[],commits:offset?[make('b')]:[make('a')],more:offset===0};}};
 const c=new WorkspaceController(service);await c.history();await c.history(true);assert.deepEqual(calls.map(x=>x.offset),[0,1]);assert.deepEqual(plain(c.view.graph.map(r=>r.commit.hash)),['a','b']);
 await c.history(false,'refs/heads/other');assert.equal(calls[2].offset,0);assert.equal(c.view.graph.length,1);
});
test('detail back unwinds commit diff, commit, changed file and file preview before closing the tool',()=>{
 const c=new WorkspaceController({});c.view.commit={hash:'a'};c.view.commitChange={id:'f'};
 assert.equal(c.back('git'),true);assert(c.view.commit);assert.equal(c.view.commitChange,undefined);assert.equal(c.back('git'),true);assert.equal(c.back('git'),false);
 c.view.change={id:'f'};assert.equal(c.back('diff'),true);assert.equal(c.back('diff'),false);c.view.filePath='a';assert.equal(c.back('tree'),true);assert.equal(c.back('tree'),false);
});
test('background cancellation rejects active and queued reads, and a late failed write cannot kill a new connection',async()=>{
 let created=0,rejectWrite;
 const session=new SshCommandSession({},(state,data)=>{
  const index=++created;
  return{ready:Promise.resolve(),done:new Promise(()=>{}),async open(){state({phase:'ready'});},send(text){if(index===1)return new Promise((_r,j)=>{rejectWrite=j;});data(text.split(' ')[0]+' '+Buffer.from('new\0'+'0\0').toString('base64')+'\n');return Promise.resolve();},close(){}};
 });
 const a=session.run('one'),b=session.run('two');const outcomes=Promise.allSettled([a,b]);for(let i=0;i<10;i++)await Promise.resolve();session.close();assert((await outcomes).every(r=>r.status==='rejected'));
 assert.equal((await session.run('new')).stdout,'new');rejectWrite(Error('late'));for(let i=0;i<10;i++)await Promise.resolve();assert.equal(session.state.phase,'ready');assert.equal(created,2);session.close();
});
test('explicit host trust gates reads and malformed replies fail rather than displaying corrupt data',async()=>{
 let resolveReady,sendCount=0,onData;const ready=new Promise(r=>resolveReady=r);
 const session=new SshCommandSession({},(state,data)=>{onData=data;return{ready,done:new Promise(()=>{}),async open(){state({phase:'verify',requiresInteraction:true});},async trust(){state({phase:'ready'});resolveReady();},async send(text){sendCount++;onData(text.split(' ')[0]+' '+Buffer.from('bad reply').toString('base64')+'\n');},close(){}};});
 const pending=session.run('read');for(let i=0;i<10;i++)await Promise.resolve();assert.equal(sendCount,0);assert.equal(session.state.requiresInteraction,true);
 await session.trust();await assert.rejects(pending,/格式错误/);assert.equal(sendCount,1);session.close();
});
test('runtime shares one command connection across projects, isolates browsing, and drops changed hosts',()=>{
 const created=[];
 class Connection {constructor(host){this.host=host;this.closed=0;created.push(this);}close(){this.closed++;}}
 class Service {constructor(connection,directory){this.connection=connection;this.directory=directory;}}
 const {WorkspaceRuntime:R}=loadEts('entry/src/main/ets/features/workspace/service/WorkspaceRuntime.ets',{
  '../../../core/ssh/SshCommandSession':{SshCommandSession:Connection},'../../../core/ssh/SshExecChannel':{SshExecChannel:class{}},
  '../../../core/ssh/SshCore':{nativeSshDataTransport:()=>({})},'../../../core/ssh/KnownHostsStore':{KnownHostsStore:class{}},
  '../../../core/credentials/CredentialRuntime':{CredentialRuntime:{configure(){},connections(){return {};}}},
  './WorkspaceImageCache':{WorkspaceImageCache:class{dispose(){}}},
    './LocalWorkspaceFiles':{LocalWorkspaceFiles:class {}},'../../../core/files/LocalFilesRuntime':{LocalFilesRuntime:{}},
  './WorkspaceService':{WorkspaceService:Service},'./WorkspaceController':{WorkspaceController},
  './RemoteEditorPreferences':{RemoteEditorPreferences:class{accepted(){return false;}accept(){}}},
  './RemoteTextFileService':{RemoteTextFileService:class{state={requiresInteraction:false};cancel(){}}},
  './RemoteFileDownload':{RemoteFileDownload:class{cancelled=0;disposed=0;state={busy:false,phase:'idle',connection:{}};snapshot(){return this.state;}cancel(){this.cancelled++;}dispose(){this.disposed++;}}},
  './DeviceDownloadFiles':{DeviceDownloadFiles:class{}}
 });
 const host={id:'h',hostname:'host',port:22,username:'u',authentication:'privateKey',credentialId:'key'};
 const a=R.open({},host,'a','/a'),b=R.open({},host,'b','/b');assert.equal(a.connection,b.connection);assert.notEqual(a.controller,b.controller);a.controller.view.filePath='keep';assert.equal(R.open({},host,'a','/a').controller.view.filePath,'keep');
 assert.equal(R.open({},{...host,name:'Renamed'},'a','/a'),a);R.pause();assert.equal(a.connection.closed,1);assert.equal(a.controller.view.filePath,'keep');assert.notEqual(a.download,b.download);assert.equal(a.download.cancelled,1);
 a.download.state={busy:true,phase:'receiving',connection:{requiresInteraction:true}};assert.equal(R.back(host,'a','/a','tree'),true);assert.equal(a.download.cancelled,2);assert.equal(a.controller.view.filePath,'keep');
 const changed=R.open({},{...host,hostname:'new-host'},'a','/a');assert.notEqual(changed.connection,a.connection);assert.equal(a.connection.closed,2);assert.equal(a.download.disposed,1);assert.equal(changed.controller.view.filePath,'');
 R.detachHost('h');assert.equal(changed.connection.closed,1);assert.equal(R.back(host,'a','/a','tree'),false);R.dispose();
});


test('project directory browsing filters files before pagination and returns navigable absolute folder paths', async t => {
  const dir = await fixture(t), names = ["子目录 ' 空间", 'z$(touch SENTINEL)'];
  for (let i = 0; i < 5; i++) await writeFile(join(dir, 'a' + i), '');
  for (const name of names) await mkdir(join(dir, name));
  await symlink(names[0], join(dir, 'linked')); await mkdir(join(dir, '.hidden'));
  const service = new api.WorkspaceService(runner, '/');
  const partial = await service.directories(dir, 2); assert.equal(partial.entries.length, 2); assert.equal(partial.more, true);
  const all = await service.directories(dir, 20); assert.equal(all.entries.length, 4); assert.equal(all.more, false);
  assert.ok(all.entries.every(entry => entry.kind === 'directory' && entry.path === all.path + '/' + entry.name));
  for (const entry of all.entries) assert.equal((await service.directories(entry.path, 20)).entries.length, 0);
  await assert.rejects(stat(join(dir, 'SENTINEL')));
  await assert.rejects(service.directories('relative/path', 20), /无效/);
  await assert.rejects(service.directories(dir + '/missing', 20));
  assert.ok((await service.directories('~', 20)).path.startsWith('/'));
  const root = await service.directories('/', 20); assert.equal(root.path, '/'); assert.ok(root.entries.every(entry => !entry.path.startsWith('//')));
});


test('composer branch read handles normal directories, unborn branches, changes and detached HEAD without scanning files', async t => {
  const dir = await fixture(t);
  const ordinary = await new api.WorkspaceService(runner, dir).context();
  assert.equal(ordinary.branch, ''); assert.equal(ordinary.repositoryRoot, '');
  const repository = await repo(t), service = new api.WorkspaceService(runner, repository);
  assert.equal((await service.context()).branch, 'main');
  await writeFile(join(repository, 'base'), 'base'); const hash = await commit(repository, 'base');
  await git(repository, 'checkout', '-b', 'feature/compact-composer');
  assert.equal((await service.context()).branch, 'feature/compact-composer');
  await mkdir(join(repository, "子目录 ' 空间"));
  const child = await new api.WorkspaceService(runner, join(repository, "子目录 ' 空间")).context();
  assert.equal(child.branch, 'feature/compact-composer'); assert.equal(child.repositoryRoot, await realpath(repository));
  const alias = join(dir, 'alias'); await symlink(repository, alias);
  assert.equal((await new api.WorkspaceService(runner, alias).context()).repositoryRoot, child.repositoryRoot);
  const worktree = join(dir, 'worktree'); await git(repository, 'worktree', 'add', '-b', 'independent', worktree);
  assert.equal((await new api.WorkspaceService(runner, worktree).context()).repositoryRoot, await realpath(worktree));
  await git(repository, 'checkout', '--detach', hash);
  assert.equal((await service.context()).branch, await git(repository, 'rev-parse', '--short', 'HEAD'));
  assert.doesNotMatch(api.branchCommand(repository), /status|diff|log --/);
});

test('branch refresh deduplicates reads, hides absent branches and preserves open tool details', async () => {
  let resolve, calls = 0;
  const c = new WorkspaceController({ context() { calls++; return new Promise(r => { resolve = branch => r({ branch, directory: '/home/test/project' }); }); } });
  c.view.rootPath = '/home/test/project'; c.view.filePath = 'keep.ts'; c.view.change = { id: 'selected' }; c.view.diff = [{ text: 'keep patch' }];
  const before = plain(c.view); let notifications = 0; c.subscribe(() => notifications++);
  const first = c.refreshBranch(), second = c.refreshBranch();
  assert.strictEqual(first, second); assert.equal(calls, 1); resolve('main'); await first;
  assert.equal(c.view.branch, 'main'); assert.deepEqual(plain({ ...c.view, branch: '' }), before);
  const same = c.refreshBranch(); resolve('main'); await same; assert.equal(notifications, 2);
  const ordinary = c.refreshBranch(); resolve(''); await ordinary; assert.equal(c.view.branch, '');
  const late = c.refreshBranch();
  c.service.status = async () => ({ root: '/repo', branch: 'newer', changes: [] });
  await c.status(); resolve('stale'); await late; assert.equal(c.view.branch, 'newer');
  c.service.context = async () => { throw Error('Disconnected'); };
  await c.refreshBranch(); assert.equal(c.view.branch, '');
});


test('composer context resolves home and exact quoted directories without changing the file browser location', async t => {
  const dir = await fixture(t), nested = join(dir, "project ' 中文\nfolder"); await mkdir(nested);
  const service = new api.WorkspaceService(runner, nested);
  const context = await service.context(); assert.equal(context.branch, ''); assert.equal(context.directory, await realpath((await service.list('', 1)).path));
  const home = await new api.WorkspaceService(runner, '~/').context(); assert.ok(home.directory.startsWith('/')); assert.equal(home.directory.includes('~'), false);
  const c = new WorkspaceController(service); c.view.path = 'child'; c.view.resolvedPath = '/old/child'; c.view.filePath = 'child/file.ts';
  await c.refreshBranch(); assert.equal(c.view.rootPath, context.directory); assert.equal(c.view.path, 'child'); assert.equal(c.view.resolvedPath, '/old/child'); assert.equal(c.view.filePath, 'child/file.ts');
});


test('a failed branch switch cannot append commits from the previous branch', async () => {
 const calls=[]; let fail=true;
 const make=hash=>({hash,parents:[],author:'a',timestamp:0,refs:'',subject:hash});
 const c=new WorkspaceController({async history(limit,ref,offset){
  calls.push({ref,offset});
  if (ref==='refs/heads/b' && fail) throw Error('temporarily offline');
  return {root:'/r',refs:[],commits:[make(ref==='refs/heads/b'?'b':'a')],more:true};
 }});
 await c.history(false,'refs/heads/a');
 await c.history(false,'refs/heads/b');
 assert.equal(c.view.historyLoaded,false);assert.equal(c.view.historyMore,false);assert.equal(c.view.graph.length,0);
 fail=false;await c.history(true);
 assert.deepEqual(plain(c.view.graph.map(r=>r.commit.hash)),['b']);
 assert.equal(calls.at(-1).offset,0);
});


test('history snapshots include detached HEAD, symbolic HEAD and tag changes',async t=>{
 const dir=await repo(t);await git(dir,'commit','--allow-empty','-m','root');await git(dir,'branch','other');
 const service=new api.WorkspaceService(runner,dir),main=await service.history(40,'');
 await git(dir,'checkout','other');const other=await service.history(40,'');
 assert.notEqual(other.snapshot,main.snapshot,'checkout to a same-tip branch changes HEAD decoration');
 await git(dir,'checkout','--detach');await git(dir,'commit','--allow-empty','-m','detached work');
 const detached=await service.history(40,'');assert.equal(detached.commits[0].subject,'detached work');
 assert(detached.commits[0].refs.includes('HEAD'));
 await git(dir,'tag','snapshot-tag','HEAD~1');const tagged=await service.history(40,'');
 assert.notEqual(tagged.snapshot,detached.snapshot,'all-ref history also tracks tags outside the branch picker');
 assert.deepEqual(plain(tagged.refs),plain(detached.refs));
});

test('history restarts from the first page when a real Git branch moves between pages',async t=>{
 const dir=await repo(t);for(const message of ['a','b','c','d'])await git(dir,'commit','--allow-empty','-m',message);
 const service=new api.WorkspaceService(runner,dir),calls=[];
 const c=new WorkspaceController({async history(limit,ref,offset){calls.push(offset);return service.history(2,ref,offset);}});
 await c.history(false,'refs/heads/main');assert.deepEqual(plain(c.view.graph.map(r=>r.commit.subject)),['d','c']);
 const selected=c.view.graph[1].commit;c.view.commit=selected;
 await git(dir,'update-ref','refs/heads/main','HEAD~1');await c.history(true);
 assert.deepEqual(calls,[0,2,0]);assert.deepEqual(plain(c.view.graph.map(r=>r.commit.subject)),['c','b']);
 assert.equal(c.view.commit,selected,'pagination refresh preserves the selected commit and its details');
 await c.history(true);assert.deepEqual(calls,[0,2,0,2]);
 assert.deepEqual(plain(c.view.graph.map(r=>r.commit.subject)),['c','b','a']);assert.equal(c.view.historyMore,false);
});

test('history reads retry once when refs change during the Git log command',async t=>{
 const dir=await repo(t);await git(dir,'commit','--allow-empty','-m','root');let calls=0;
 const movingRunner={async run(command){calls++;return runner.run(command.replace('history_after=$(history_snapshot)',
  'git update-ref refs/heads/race HEAD\nhistory_after=$(history_snapshot)'));}};
 const history=await new api.WorkspaceService(movingRunner,dir).history(40,'');
 assert.equal(calls,2);assert(history.snapshot.includes('refs/heads/race '));
 assert.deepEqual(plain(history.commits.map(c=>c.subject)),['root']);assert(history.refs.includes('refs/heads/race'));
});

test('history reads stop retrying when refs keep changing',async t=>{
 const dir=await repo(t);await git(dir,'commit','--allow-empty','-m','root');let calls=0;
 const movingRunner={async run(command){calls++;return runner.run(command.replace('history_after=$(history_snapshot)',
  'git update-ref refs/heads/race-'+calls+' HEAD\nhistory_after=$(history_snapshot)'));}};
 await assert.rejects(new api.WorkspaceService(movingRunner,dir).history(40,''),/正在变化/);assert.equal(calls,2);
});

test('pagination refresh is bounded even when every returned snapshot changes',async()=>{
 const calls=[],make=hash=>({hash,parents:[],author:'a',timestamp:1,refs:'',subject:hash});
 const c=new WorkspaceController({async history(limit,ref,offset){calls.push(offset);return {root:'/r',refs:[],
  commits:[make('page-'+calls.length)],more:true,snapshot:'snapshot-'+calls.length};}});
 await c.history();await c.history(true);assert.deepEqual(calls,[0,1,0]);
 assert.deepEqual(plain(c.view.graph.map(r=>r.commit.hash)),['page-3']);assert.equal(c.view.historyLoading,false);
});

test('a late snapshot refresh cannot replace a newly selected branch',async()=>{
 let aCalls=0,releaseReload,enteredReload;
 const reloadEntered=new Promise(resolve=>enteredReload=resolve),reloadResult=new Promise(resolve=>releaseReload=resolve);
 const make=(hash,snapshot)=>({root:'/r',refs:[],commits:[{hash,parents:[],author:'a',timestamp:1,refs:'',subject:hash}],more:true,snapshot});
 const c=new WorkspaceController({async history(limit,ref,offset){
  if(ref==='refs/heads/b')return make('b','b1');
  aCalls++;if(aCalls===1)return make('a','a1');if(aCalls===2)return make('old-a-page','a2');
  enteredReload();return reloadResult;
 }});
 await c.history(false,'refs/heads/a');const pending=c.history(true);await reloadEntered;
 await c.history(false,'refs/heads/b');releaseReload(make('late-a','a2'));await pending;
 assert.equal(c.view.ref,'refs/heads/b');assert.deepEqual(plain(c.view.graph.map(r=>r.commit.hash)),['b']);
 assert.equal(c.view.historyError,'');assert.equal(c.view.historyLoading,false);
});


test('retrying a failed history page retains earlier pages and resumes its offset',async()=>{
 const calls=[],make=hash=>({hash,parents:[],author:'a',timestamp:1,refs:'',subject:hash});let fail=true;
 const c=new WorkspaceController({async history(limit,ref,offset){calls.push(offset);
  if(offset===2&&fail)throw Error('page temporarily unavailable');
  return {root:'/r',refs:[],commits:[make(['a','b','c'][offset])],more:offset<2,snapshot:'stable'};
 }});
 await c.history();await c.history(true);await c.history(true);
 assert.deepEqual(calls,[0,1,2]);assert.deepEqual(plain(c.view.graph.map(r=>r.commit.hash)),['a','b']);
 assert.equal(c.view.historyError,'page temporarily unavailable');
 fail=false;await c.retryHistory();assert.deepEqual(calls,[0,1,2,2]);
 assert.deepEqual(plain(c.view.graph.map(r=>r.commit.hash)),['a','b','c']);assert.equal(c.view.historyError,'');
 assert.equal(c.view.historyMore,false);
});

test('retrying a failed snapshot refresh restarts at the first page',async()=>{
 const calls=[],make=(hash,snapshot)=>({root:'/r',refs:[],commits:[{hash,parents:[],author:'a',timestamp:1,refs:'',subject:hash}],more:true,snapshot});
 const c=new WorkspaceController({async history(limit,ref,offset){calls.push(offset);
  if(calls.length===1)return make('old','before');if(calls.length===2)return make('changed-page','after');
  if(calls.length===3)throw Error('refresh temporarily unavailable');return make('new-head','after');
 }});
 await c.history();await c.history(true);assert.deepEqual(calls,[0,1,0]);
 assert.deepEqual(plain(c.view.graph.map(r=>r.commit.hash)),['old']);
 await c.retryHistory();assert.deepEqual(calls,[0,1,0,0]);
 assert.deepEqual(plain(c.view.graph.map(r=>r.commit.hash)),['new-head']);assert.equal(c.view.historyError,'');
});

test('image previews read complete chunked bytes within the SSH frame limit and keep tool reads bounded', async t => {
 const dir=await fixture(t),name="图片 ' $(touch SENTINEL).PNG",bytes=Buffer.alloc(2200001);
 for(let i=0;i<bytes.length;i++)bytes[i]=i%256;
 await writeFile(join(dir,name),bytes);
 let calls=0,writes=0;
 const bounded={async run(command){calls++;const result=await runner.run(command);assert.ok(Buffer.byteLength(result.stdout)<2*1024*1024);return result;}};
 const writer={write(path,data){writes++;assert.equal(path,name);assert.deepEqual(Buffer.from(data),bytes);return 'file://preview.png';}};
 const service=new api.WorkspaceService(bounded,dir,undefined,writer);
 const tool=await service.file(name);assert.equal(tool.imageSource,undefined);assert.equal(tool.text,'');assert.equal(calls,1);assert.equal(writes,0);
 const image=await service.file(name,true);assert.equal(image.imageSource,'file://preview.png');assert.equal(image.size,bytes.length);
 assert.equal(image.binary,true);assert.equal(image.truncated,false);assert.equal(writes,1);assert.equal(calls,8);
 await assert.rejects(stat(join(dir,'SENTINEL')), {code:'ENOENT'});
});
test('cancelled, changing and oversize SSH images never publish a partial cache file', async t => {
 const dir=await fixture(t),bytes=Buffer.alloc(500000,42);await writeFile(join(dir,'photo.jpg'),bytes);
 let writes=0,current=true,chunks=0;
 const writer={write(){writes++;return 'file://should-not-exist';}};
 const cancelled={async run(command){const result=await runner.run(command);if(command.includes('dd if=')){chunks++;current=false;}return result;}};
 await assert.rejects(new api.WorkspaceService(cancelled,dir,undefined,writer).file('photo.jpg',true,()=>current),{message:zh('workspace_remote_read_cancelled_try_again')});
 assert.equal(chunks,1);assert.equal(writes,0);
 const changed={async run(command){const result=await runner.run(command);return command.includes('dd if=')?{...result,stdout:'1\0'+result.stdout.split('\0')[1]}:result;}};
 await assert.rejects(new api.WorkspaceService(changed,dir,undefined,writer).file('photo.jpg',true),{message:zh('workspace_the_file_changed_while_being_read_try_again')});
 await truncate(join(dir,'photo.jpg'),16*1024*1024+1);
 const oversized=await new api.WorkspaceService(runner,dir,undefined,writer).file('photo.jpg',true);
 assert.equal(oversized.imageSource,undefined);assert.equal(oversized.binary,true);assert.equal(writes,0);
});
test('SVG preview retains editable source and Markdown classification handles common suffixes', async t => {
 const dir=await fixture(t),svg='<svg xmlns="http://www.w3.org/2000/svg"><text>你好</text></svg>';
 await writeFile(join(dir,'icon.SVG'),svg);
 const file=await new api.WorkspaceService(runner,dir,undefined,{write(_,bytes){assert.equal(Buffer.from(bytes).toString(),svg);return 'file://icon.svg';}}).file('icon.SVG',true);
 assert.equal(file.text,svg);assert.equal(file.binary,false);assert.equal(file.imageSource,'file://icon.svg');
 const formats=loadEts('entry/src/main/ets/core/files/FilePreview.ets');
 for(const extension of ['PNG','jpg','JPEG','gif','webp','bmp','svg','heic','heif'])assert.ok(formats.imagePreviewMime('dir/a.'+extension));
 for(const extension of ['md','MARKDOWN','mdown','mkd'])assert.equal(formats.markdownPreview('dir/readme.'+extension),true);
 assert.equal(formats.markdownPreview('readme.md.txt'),false);assert.equal(formats.imagePreviewMime('notes.txt'),'');
});
