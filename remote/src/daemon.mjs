import {sessionResources} from './session-resources.mjs';
import fs from 'node:fs';
import net from 'node:net';
import {randomUUID} from 'node:crypto';
import { runtimePaths } from './paths.mjs';
import { EventStore } from './event-store.mjs';
import { RunService, sdkAvailable } from './run-service.mjs';
import { JsonLineDecoder, sendFrame } from './jsonl.mjs';
import { fail, text, cursor, publicError } from './errors.mjs';
import { checkCredentials } from './model.mjs';
import { BUILTIN_PLUGINS } from './plugins.mjs';
export const VERSION = '0.1.8';

function acquireLock(paths) {
  // Publish complete owner metadata atomically. An interrupted write cannot leave an empty main lock.
  const owner={pid:process.pid,nonce:randomUUID()};const claim=paths.lock+'.claim-'+owner.nonce;
  fs.writeFileSync(claim,JSON.stringify(owner),{flag:'wx',mode:0o600});
  try {
    try {fs.linkSync(claim,paths.lock);return true;}catch(error){if(error.code!=='EEXIST')throw error;}
    // Serialize stale-lock reclamation. Never let two starters unlink a new daemon's lock.
    const reaper=paths.lock+'.reaper';
    try {fs.linkSync(claim,reaper);}catch(error){if(error.code==='EEXIST')return false;throw error;}
    try {
      let previous;try{previous=JSON.parse(fs.readFileSync(paths.lock,'utf8'));}catch(error){if(error.code==='ENOENT'){try{fs.linkSync(claim,paths.lock);return true;}catch{return false;}}return false;}
      if(!Number.isInteger(previous.pid)||previous.pid<=0)return false;
      try{process.kill(previous.pid,0);return false;}catch(error){if(error.code!=='ESRCH')return false;}
      fs.unlinkSync(paths.lock);
      try{fs.linkSync(claim,paths.lock);return true;}catch(error){if(error.code==='EEXIST')return false;throw error;}
    }finally{fs.unlinkSync(reaper);}
  }finally{fs.unlinkSync(claim);}
}
export async function startDaemon({dataDir,runOptions={},check=checkCredentials}={}) {
  process.umask(0o077);
  const paths=runtimePaths(dataDir);
  if(!acquireLock(paths))return null;
  const sockets=new Set();let closing=false;
  let store,runs,server;
  function releaseLock(){try{const owner=JSON.parse(fs.readFileSync(paths.lock,'utf8'));if(owner.pid===process.pid)fs.unlinkSync(paths.lock);}catch{}}
  try {
    try{fs.unlinkSync(paths.socket);}catch(error){if(error.code!=='ENOENT')throw error;}
    store=new EventStore(paths.data);store.recoverInterrupted();runs=new RunService(store,runOptions);
    server=net.createServer(socket=>{
      sockets.add(socket);socket.on('error',()=>{});
      const subscribed=new Set();let initialized=false,queue=Promise.resolve();
      const onEvent=event=>{if(subscribed.has(event.sessionId))sendFrame(socket,{v:1,event});};
      store.on('event',onEvent);
      socket.on('close',()=>{sockets.delete(socket);store.off('event',onEvent);});
      async function handle(request){
        const id=typeof request?.id==='string'?request.id:null;
        try {
          if(closing)fail('SERVER_STOPPING','远端服务正在更新，请重新连接');
          if(request?.v!==1)fail('PROTOCOL_MISMATCH','App 与远端协议版本不一致');
          text(id,'请求标识',160);text(request.method,'方法',80);
          const p=request.params??{};if(typeof p!=='object'||Array.isArray(p)||p===null)fail('INVALID_ARGUMENT','参数无效');
          if(request.method!=='hello'&&!initialized)fail('HANDSHAKE_REQUIRED','请先进行协议握手');
          let result;
          switch(request.method){
            case 'hello':
              if(p.protocolVersion!==1)fail('PROTOCOL_MISMATCH','App 与远端协议版本不一致');
              initialized=true;
              result={protocolVersion:1,version:VERSION,pid:process.pid,sdkReady:sdkAvailable(),capabilities:['sessions','sessions.resume','events.resume','runs.stop','credentials.memory','plugins.builtin','upgrade.idle','runs.queue','session.usage','session.compact','session.fork','tools.diff','input.images','session.resources']};break;
            case 'plugins.list':result={plugins:BUILTIN_PLUGINS};break;
            case 'credentials.check':result=await check(p);break;
            case 'session.ensure':result=store.ensure(p);break;
            case 'session.resume':{
              // The snapshot is the initial event boundary. Do not await between
              // ensure, subscription and the response below: live worker events
              // must follow this one snapshot, without replaying its history.
              const snapshot=store.ensure(p);
              subscribed.add(snapshot.sessionId);
              result={snapshot};break;
            }
            case 'session.list':result={sessions:store.list()};break;
            case 'session.read':result=store.snapshot(p.sessionId);break;
            case 'session.subscribe':{
              const after=cursor(p.afterSeq);const record=store.record(p.sessionId);
              if(after>record.snapshot.latestSeq)fail('INVALID_CURSOR','事件游标超过服务端记录，请重新读取快照');
              // No await between attaching, taking the replay boundary, and sending the snapshot.
              subscribed.add(p.sessionId);const events=store.eventsAfter(p.sessionId,after);
              for(const event of events)sendFrame(socket,{v:1,event});
              result={snapshot:store.snapshot(p.sessionId),replayed:events.length};break;
            }
            case 'session.unsubscribe':subscribed.delete(p.sessionId);result={unsubscribed:true};break;
            case 'session.resources':{const snapshot=store.snapshot(p.sessionId);result=await sessionResources({cwd:snapshot.cwd,sessionDir:store.directory(snapshot.sessionId)});break;}
            case 'run.start':result=runs.start(p);break;
            case 'run.enqueue':result=runs.enqueue(p);break;
            case 'run.queueCancel':result=runs.cancelQueued(p);break;
            case 'session.compact':result=runs.compact(p);break;
            case 'session.fork':result=await runs.forkSessionAt(p);break;
            case 'run.lookup':result=runs.lookup(p);break;
            case 'run.stop':result=runs.stop(p);break;
            case 'server.shutdownIfIdle':
              if(runs.isBusy())fail('UPGRADE_BUSY','远端有运行中的任务，空闲后再更新');
              closing=true;result={stopping:true};break;
            default:fail('METHOD_NOT_FOUND','远端不支持此操作');
          }
          sendFrame(socket,{v:1,id,result});
          if(closing)setImmediate(()=>{void close();});
        }catch(error){sendFrame(socket,{v:1,id,error:publicError(error)});}
      }
      const decoder=new JsonLineDecoder(request=>{queue=queue.then(()=>handle(request)).catch(()=>socket.destroy());},error=>{sendFrame(socket,{v:1,id:null,error:publicError(error)});if(error.code==='FRAME_TOO_LARGE')socket.end();});
      socket.on('data',data=>decoder.push(data));
    });
    await new Promise((resolve,reject)=>{server.once('error',reject);server.listen(paths.socket,()=>{server.off('error',reject);resolve();});});
    fs.chmodSync(paths.socket,0o600);
  }catch(error){releaseLock();throw error;}
  let closePromise;
  function close(){
    if(closePromise)return closePromise;
    closing=true;
    closePromise=(async()=>{
      await runs.shutdown();
      for(const socket of sockets){socket.end();setTimeout(()=>socket.destroy(),200).unref();}
      await new Promise(resolve=>server.close(resolve));releaseLock();
      try{fs.unlinkSync(paths.socket);}catch{}
    })();return closePromise;
  }
  return {store,runs,paths,server,close};
}
