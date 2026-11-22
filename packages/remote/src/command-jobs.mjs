import fs from 'node:fs';
import path from 'node:path';
import { createHash } from 'node:crypto';
import { spawn } from 'node:child_process';
import { fileURLToPath } from 'node:url';
import { fail, text } from './errors.mjs';
import { workerEnvironment } from './environment.mjs';
import {inside} from './workspace-git.mjs';

export const terminalCommandStates = new Set(['completed','failed','cancelled','interrupted']);
export function writeJob(file, value) {
  const temporary = file + '.tmp-' + process.pid;
  const fd = fs.openSync(temporary, 'w', 0o600);
  try { fs.writeFileSync(fd, JSON.stringify(value)); fs.fsyncSync(fd); } finally { fs.closeSync(fd); }
  fs.renameSync(temporary, file);
}
export function commandDirectory(value) {
  if (value !== undefined && (typeof value !== 'string' || !path.isAbsolute(value) || value.includes('\0') || value.length > 4096)) fail('INVALID_ARGUMENT','请使用绝对工作目录');
  try { const cwd = fs.realpathSync(value ?? process.env.HOME); if (!fs.statSync(cwd).isDirectory()) throw Error(); return cwd; }
  catch { fail('DIRECTORY_NOT_FOUND','远端工作目录不存在或无法访问'); }
}
function alive(pid) { if (!Number.isInteger(pid) || pid <= 0) return false; try { process.kill(pid,0); return true; } catch(error) { return error.code !== 'ESRCH'; } }

/** Jobs outlive the SSH bridge and daemon. Only the dedicated worker owns state after launch. */
export class CommandJobService {
  constructor(dataDir, { maxActive = 4, environment = () => ({}) } = {}) {
    this.directory = path.join(dataDir,'command-jobs'); fs.mkdirSync(this.directory,{recursive:true,mode:0o700});
    this.maxActive = maxActive; this.environment = environment;
  }
  folder(id) { if (typeof id !== 'string' || !/^[A-Za-z0-9_-]{1,160}$/.test(id)) fail('INVALID_ARGUMENT','任务 ID 无效'); return path.join(this.directory,id); }
  has(id) { return fs.existsSync(path.join(this.folder(id),'state.json')); }
  record(id) {
    try { return JSON.parse(fs.readFileSync(path.join(this.folder(id),'state.json'),'utf8')); }
    catch(error) { if(error.code === 'ENOENT') fail('JOB_NOT_FOUND','远端尚无此任务记录；不要自动重新执行'); throw error; }
  }
  state(record) {
    if (terminalCommandStates.has(record.status)) return record.status;
    // Never signal a recovered PID: cancellation uses a job-specific file consumed by its owner.
    if ((!alive(record.pid) || Date.now()-Date.parse(record.updatedAt)>10000) && Date.now() - Date.parse(record.createdAt) > 15000) return 'unknown';
    return record.status;
  }
  busyCount() {
    return fs.readdirSync(this.directory).filter(id => { try { const value=this.record(id);
      return !terminalCommandStates.has(value.status) && (alive(value.pid)||Date.now()-Date.parse(value.createdAt)<15000);
    } catch { return false; } }).length;
  }
  isBusy() { return this.busyCount()>0; }
  isBusyAt(root){
    return fs.readdirSync(this.directory).some(id=>{try{const r=this.record(id);return !terminalCommandStates.has(r.status)&&
      (alive(r.pid)||Date.now()-Date.parse(r.createdAt)<15000)&&(inside(root,r.cwd)||inside(r.cwd,root));}catch{return false;}});
  }
  start(params) {
    const id=text(params.jobId,'任务 ID',160), folder=this.folder(id);
    const command=text(params.command,'命令',32000);
    if(command.includes('\0'))fail('INVALID_ARGUMENT','命令包含无效字符');
    const timeoutSeconds=params.timeoutSeconds ?? 120;
    if(!Number.isSafeInteger(timeoutSeconds)||timeoutSeconds<1||timeoutSeconds>3600)fail('INVALID_ARGUMENT','命令超时范围为 1 至 3600 秒');
    const origin=text(params.sourceSessionId,'来源会话',160);
    // Compare the requested path, not its resolution: a retry must still find an already accepted job after a directory moves.
    const hash=createHash('sha256').update(JSON.stringify({command,directory:params.cwd??null,timeoutSeconds,origin})).digest('hex');
    if(fs.existsSync(path.join(folder,'state.json'))) { const existing=this.record(id); if(existing.hash!==hash)fail('JOB_CONFLICT','同一任务 ID 的请求内容不同'); return {commandJob:this.read({jobId:id,limit:1}).commandJob,duplicate:true}; }
    const cwd=commandDirectory(params.cwd);
    const active=fs.readdirSync(this.directory).filter(id=>{try{const r=this.record(id);return !terminalCommandStates.has(r.status)&& (alive(r.pid)||Date.now()-Date.parse(r.createdAt)<15000);}catch{return false;}});
    if(active.length>=this.maxActive)fail('CAPACITY_EXCEEDED','远端命令并发已满，请等待后再试');
    fs.mkdirSync(folder,{mode:0o700});
    const now=new Date().toISOString();
    const record={jobId:id,status:'preparing',cwd,command,timeoutSeconds,sourceSessionId:origin,hash,createdAt:now,updatedAt:now,pid:null};
    writeJob(path.join(folder,'state.json'),record);
    try {
      const child=spawn(process.execPath,[fileURLToPath(new URL('./command-job-worker.mjs',import.meta.url)),folder],{detached:true,stdio:'ignore',env:{...workerEnvironment(),...this.environment()}});
      child.on('error',()=>{try{const current=this.record(id);if(current.status==='preparing'&&!current.pid)writeJob(path.join(folder,'state.json'),{...current,status:'failed',error:'无法启动命令进程',updatedAt:new Date().toISOString()});}catch{}});
      child.unref();
    } catch { writeJob(path.join(folder,'state.json'),{...record,status:'failed',error:'无法启动命令进程'}); }
    return {commandJob:{jobId:id,status:'preparing',cwd,createdAt:now,updatedAt:now,output:'',nextOffset:0,hasMore:false}};
  }
  read(params) {
    const record=this.record(params.jobId); const folder=this.folder(record.jobId);
    const offset=params.offset??0,limit=params.limit??8000;
    if(!Number.isSafeInteger(offset)||offset<0||!Number.isSafeInteger(limit)||limit<1||limit>16000)fail('INVALID_ARGUMENT','输出游标或长度无效');
    let output='';try{output=fs.readFileSync(path.join(folder,'output.txt'),'utf8');}catch(error){if(error.code!=='ENOENT')throw error;}
    if(offset>output.length)fail('INVALID_CURSOR','输出游标超过记录长度');
    const end=Math.min(output.length,offset+limit);
    const status=this.state(record);
    return {commandJob:{jobId:record.jobId,status,cwd:record.cwd,createdAt:record.createdAt,updatedAt:record.updatedAt,
      output:output.slice(offset,end),nextOffset:end,hasMore:end<output.length,truncated:record.truncated??false,
      exitCode:record.exitCode??null,signal:record.signal??null,error:status==='unknown'?'命令进程失联，结果未确认；请核对实际操作，勿重复提交':record.error??'',
      cancelRequested:fs.existsSync(path.join(folder,'cancel'))}};
  }
  cancel(params) {
    const record=this.record(params.jobId);
    if(!terminalCommandStates.has(record.status)) fs.writeFileSync(path.join(this.folder(record.jobId),'cancel'),'cancel',{mode:0o600});
    const result=this.read({jobId:record.jobId,limit:1});
    if(!terminalCommandStates.has(result.commandJob.status)&&result.commandJob.status!=='unknown')result.commandJob.status='cancel_requested';
    return result;
  }
}
