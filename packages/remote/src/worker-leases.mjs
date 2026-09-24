import fs from 'node:fs';
import path from 'node:path';
import {randomUUID} from 'node:crypto';
import {fail} from './errors.mjs';
const filename=directory=>path.join(directory,'worker.json');
export function processAlive(pid){try{process.kill(pid,0);return true;}catch(error){return error.code!=='ESRCH';}}
export function readLease(directory){
 const file=filename(directory);if(!fs.existsSync(file))return null;
 try{if(!fs.lstatSync(file).isFile())throw Error();const lease=JSON.parse(fs.readFileSync(file,'utf8'));if(!Number.isInteger(lease.pid)||lease.pid<=0||typeof lease.runId!=='string')throw Error();return lease;}
 catch{fail('STATE_CORRUPT','执行进程记录损坏，请核对远端进程后恢复');}
}
export function writeLease(directory,lease){
 const temporary=filename(directory)+'.'+randomUUID();const fd=fs.openSync(temporary,'wx',0o600);
 try{fs.writeFileSync(fd,JSON.stringify(lease));fs.fsyncSync(fd);}finally{fs.closeSync(fd);}
 fs.renameSync(temporary,filename(directory));
}
export function clearLease(directory,runId){const lease=readLease(directory);if(lease?.runId===runId)fs.unlinkSync(filename(directory));}
