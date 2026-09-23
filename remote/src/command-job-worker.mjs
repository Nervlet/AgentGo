import fs from 'node:fs';
import path from 'node:path';
import { spawn } from 'node:child_process';
import { StringDecoder } from 'node:string_decoder';
import { writeJob } from './command-jobs.mjs';
process.umask(0o077);
const folder=process.argv[2],file=path.join(folder,'state.json');
const record=JSON.parse(fs.readFileSync(file,'utf8'));
if(record.status!=='preparing'||record.pid)process.exit(1);
record.pid=process.pid;record.status='running';record.updatedAt=new Date().toISOString();writeJob(file,record);
let stopping='',killTimer,child;
const output=fs.openSync(path.join(folder,'output.txt'),'w',0o600);let bytes=0;const maxBytes=2*1024*1024;
function append(value){if(!value)return;const buffer=Buffer.from(value);const remaining=maxBytes-bytes;if(remaining<=0){record.truncated=true;return;}const text=buffer.length<=remaining?value:buffer.subarray(0,remaining).toString('utf8').replace(/\uFFFD$/,'');const written=Buffer.from(text);let offset=0;while(offset<written.length){const count=fs.writeSync(output,written,offset,written.length-offset);if(count<=0)throw Error('OUTPUT_WRITE_FAILED');offset+=count;}bytes+=written.length;if(buffer.length>remaining)record.truncated=true;}
function kill(signal){try{if(child?.pid)process.kill(-child.pid,signal);}catch{}}
function stop(reason){if(stopping)return;stopping=reason;record.status='cancel_requested';record.updatedAt=new Date().toISOString();writeJob(file,record);kill('SIGTERM');killTimer=setTimeout(()=>kill('SIGKILL'),1500);}
if(fs.existsSync(path.join(folder,'cancel'))){record.status='cancelled';record.updatedAt=new Date().toISOString();writeJob(file,record);fs.closeSync(output);process.exit(0);}
child=spawn('/bin/sh',['-c',record.command],{cwd:record.cwd,env:process.env,detached:true,stdio:['ignore','pipe','pipe']});
const stdout=new StringDecoder('utf8'),stderr=new StringDecoder('utf8');
child.stdout.on('data',d=>append(stdout.write(d)));child.stderr.on('data',d=>append(stderr.write(d)));
child.on('error',()=>{record.error='无法启动命令，请检查工作目录和 shell';});
const heartbeat=setInterval(()=>{record.updatedAt=new Date().toISOString();writeJob(file,record);},2000);
const timeout=setTimeout(()=>stop('timeout'),record.timeoutSeconds*1000);
const cancel=setInterval(()=>{if(fs.existsSync(path.join(folder,'cancel')))stop('cancel');},200);
// Close descendants even when a shell exits before its background children finish writing.
child.on('exit',()=>{kill('SIGTERM');setTimeout(()=>kill('SIGKILL'),1500).unref();});
child.on('close',(code,signal)=>{
  clearTimeout(timeout);clearInterval(cancel);clearInterval(heartbeat);clearTimeout(killTimer);kill('SIGKILL');
  append(stdout.end());append(stderr.end());fs.fsyncSync(output);fs.closeSync(output);
  record.status=stopping==='cancel'?'cancelled':stopping==='timeout'?'failed':code===0?'completed':'failed';
  record.exitCode=code;record.signal=signal;record.updatedAt=new Date().toISOString();
  if(stopping==='timeout')record.error='命令执行超时，进程已停止';writeJob(file,record);
});
process.on('SIGTERM',()=>stop('cancel'));

process.on('uncaughtException',()=>{kill('SIGKILL');try{record.status='failed';record.error='无法保存命令状态，已终止命令进程';record.updatedAt=new Date().toISOString();writeJob(file,record);}catch{}process.exit(1);});
