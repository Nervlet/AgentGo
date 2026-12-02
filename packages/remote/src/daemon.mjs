import { McpConfiguration } from './mcp-configuration.mjs';
import { CommandJobService, commandDirectory } from './command-jobs.mjs';
import {sessionResources} from './session-resources.mjs';
import fs from 'node:fs';
import net from 'node:net';
import {randomUUID} from 'node:crypto';
import { runtimePaths, runtimeArchiveSha256 } from './paths.mjs';
import { EventStore } from './event-store.mjs';
import { RunService, sdkAvailable } from './run-service.mjs';
import { JsonLineDecoder, sendFrame } from './jsonl.mjs';
import { fail, text, publicError } from './errors.mjs';
import { checkCredentials } from './model.mjs';
import { BuiltinPluginService } from './plugins.mjs';
import { SessionTitleService } from './session-title-service.mjs';
import { SideChatService } from './side-chat-service.mjs';
import { remoteEnvironment } from './environment.mjs';
import {WorktreeService} from './worktree-service.mjs';
import {inside,inspectWorkspace,initializationPreview,initializeWorkspace} from './workspace-git.mjs';
import { API_VERSION } from './protocol.mjs';
import { compareRuntimeVersions, parseRuntimeVersion } from './runtime-version.mjs';
import { RuntimeUpdateGate } from './runtime-update.mjs';
export const VERSION = '0.1.50';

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
export async function startDaemon({dataDir,environment='stable',runOptions={},pluginOptions={},check=checkCredentials}={}) {
  process.umask(0o077);
  const runtimeSha256 = runtimeArchiveSha256();
  const scope=remoteEnvironment(environment);
  const mcp=new McpConfiguration(scope.resourceHome);
  const paths=runtimePaths(dataDir);
  if(!acquireLock(paths))return null;
  const sockets=new Set();let closing=false,admissions=0;
  const updateGate=new RuntimeUpdateGate(VERSION);
  let store,runs,server,plugins,titles,sideChats,commands,worktrees;
  function updateStatus(){
    runs.isBusy();
    const ids=new Set([...runs.active.keys(),...runs.recovering.keys(),...runs.mutating,
      ...worktrees.integrating.keys(),...worktrees.preparing.keys()]);
    return {targetVersion:updateGate.target(),blockedSessions:[...ids].filter(sessionId=>store.sessions.has(sessionId)).map(sessionId=>({sessionId,title:store.record(sessionId).snapshot.title})),
      commandJobs:commands.busyCount(),pluginBusy:!!(plugins.curated.busy()||plugins.curated.installations.size||plugins.curated.activation),admissions};
  }
  function busy(){return runs.isBusy()||commands.isBusy()||admissions>0||plugins.curated.busy()||plugins.curated.installations.size||plugins.curated.activation;}
  function releaseLock(){try{const owner=JSON.parse(fs.readFileSync(paths.lock,'utf8'));if(owner.pid===process.pid)fs.unlinkSync(paths.lock);}catch{}}
  try {
    try{fs.unlinkSync(paths.socket);}catch(error){if(error.code!=='ENOENT')throw error;}
    store=new EventStore(paths.data);store.recoverInterrupted();
    worktrees=new WorktreeService(store,{busy:(root,sessionId)=>{
      if(commands?.isBusyAt(root))return true;
      return [...(runs?.active.keys()??[]),...(runs?.recovering.keys()??[])].some(id=>id!==sessionId&&
        inside(root,store.record(id).snapshot.cwd));
    },...runOptions.worktreeOptions});
    await worktrees.recover();
    plugins=new BuiltinPluginService(paths.data,{...pluginOptions,isBusy:()=>(runs?.isBusy()??false)||(commands?.isBusy()??false),sessionInfo:sessionId=>{
      runs?.isBusy();
      return {active:(runs?.active.has(sessionId)??false)||(runs?.recovering.has(sessionId)??false),title:store.list().find(item=>item.sessionId===sessionId)?.title};
    }});
    runs=new RunService(store,{...runOptions,worktrees,resourceHome:scope.resourceHome,pluginEnvironment:sessionId=>plugins.environment(sessionId)});
    commands=new CommandJobService(paths.data,{environment:()=>plugins.environment()});
    await plugins.start();
    titles=new SessionTitleService(store,{environment:()=>plugins.environment(),...runOptions.titleOptions});
    sideChats=new SideChatService(store,{environment:sessionId=>plugins.environment(sessionId),...runOptions.sideChatOptions});
    server=net.createServer(socket=>{
      sockets.add(socket);socket.on('error',()=>{});
      const subscribed=new Set();let initialized=false,inspected=false,queue=Promise.resolve();
      const onEvent=event=>{if(subscribed.has(event.sessionId))sendFrame(socket,{v:3,event});};
      store.on('event',onEvent);
      socket.on('close',()=>{sideChats.closeOwner(socket);updateGate.release(socket);sockets.delete(socket);store.off('event',onEvent);});
      async function handle(request){
        if(socket.destroyed)return;
        const id=typeof request?.id==='string'?request.id:null;
        let admitted=false;
        try {
          if(closing)fail('SERVER_STOPPING','远端服务正在更新，请重新连接');
          if(request?.method==='hello'){initialized=false;inspected=false;sideChats.closeOwner(socket);updateGate.release(socket);}
          if(request?.v!==3)fail('PROTOCOL_MISMATCH','App 与远端协议版本不一致');
          text(id,'请求标识',160);text(request.method,'方法',80);
          const p=request.params??{};if(typeof p!=='object'||Array.isArray(p)||p===null)fail('INVALID_ARGUMENT','参数无效');
          if(request.method!=='hello'&&!initialized&&!(inspected&&['server.shutdownIfIdle','server.prepareUpdate','server.updateStatus'].includes(request.method)))fail('HANDSHAKE_REQUIRED','请先进行协议握手');
          const runAdmission=['run.start','run.continue','run.retry','session.compact','workspace.integrate','workspace.revert'].includes(request.method)||
            (request.method==='run.enqueue'&&p.mode!=='steer');
          const commandAdmission=request.method==='command.start';
          const otherAdmission=['session.fork','session.title.generate','session.suggestion.generate','session.side.ask','workspace.initializeGit','workspace.configure','plugins.curated.install','credentials.check'].includes(request.method);
          const duplicate=runAdmission?runs.lookup(p).accepted:commandAdmission?commands.has(p.jobId):false;
          if((runAdmission||commandAdmission||otherAdmission)&&!duplicate){updateGate.admit();admissions++;admitted=true;}
          let result;
          switch(request.method){
            case 'hello':
              if(p.protocolVersion!==3)fail('PROTOCOL_MISMATCH','App 与远端协议版本不一致');
              if(p.inspect!==true&&p.apiVersion!==API_VERSION)fail('CLIENT_API_MISMATCH','The app and remote Agent APIs are incompatible. Existing connections and tasks were left running. Update the app or use a compatible remote runtime.');
              inspected=p.inspect===true;initialized=!inspected;if(inspected)subscribed.clear();
              result={...(updateGate.target()?{runtimeUpdate:updateStatus()}:{}),protocolVersion:3,apiVersion:API_VERSION,inspectionOnly:inspected,version:VERSION,runtimeSha256,pid:process.pid,environment:scope.name,sdkReady:sdkAvailable(),capabilities:['sessions','sessions.resume','session.history','session.navigation','session.detail','session.changes','session.model','plugins.network-proxy.revisions','runs.stop','runs.recover','credentials.memory','credentials.oauth.openai-codex','plugins.builtin','plugins.configure','plugins.network-proxy','plugins.curated','maintenance.idle','maintenance.drain','upgrade.monotonic','runs.queue','runs.queue.steer','runs.queue.dismiss','session.usage','session.compact','session.fork','session.edit','tools.diff','input.images','session.resources','tools.codemode','tools.mcp','mcp.configure','session.delete','session.title','session.suggestion','session.side','session.artifacts','jobs.command','runs.read','directory.verify','workspace.worktree']};break;
            case 'plugins.curated.status':case 'plugins.curated.configure':case 'plugins.curated.install':case 'plugins.curated.tools':case 'plugins.curated.call':case 'plugins.curated.read':case 'plugins.curated.lease':
            case 'plugins.list':case 'plugins.status':case 'plugins.configure':case 'plugins.update':case 'plugins.select':case 'plugins.test':result=await plugins.handle(request.method,p);break;
            case 'mcp.list':result=mcp.list();break;
            case 'mcp.readSecrets':result=mcp.readSecrets(p.mcpServerId,p.revision);break;
            case 'mcp.save':result=mcp.save(p.mcpDraft);break;
            case 'mcp.remove':result=mcp.remove(p.mcpServerId,p.revision);break;
            case 'command.start':if(!commands.has(p.jobId)){worktrees.assertAvailable(commandDirectory(p.cwd));await plugins.prepare();worktrees.assertAvailable(commandDirectory(p.cwd));}result=commands.start(p);break;
            case 'command.read':result=commands.read(p);break;
            case 'command.cancel':result=commands.cancel(p);break;
            case 'directory.verify':result={cwd:commandDirectory(p.cwd)};break;
            case 'workspace.inspect':result={workspaceInfo:await inspectWorkspace(store.record(p.sessionId).snapshot.workspace?.sourceCwd??store.record(p.sessionId).snapshot.cwd)};break;
            case 'workspace.previewGit':result={gitPreview:await initializationPreview(store.record(p.sessionId).snapshot.cwd,p.ignoreText)};break;
            case 'workspace.initializeGit':case 'workspace.configure':{
              runs.isBusy();
              if(runs.mutating.has(p.sessionId)||runs.recovering.has(p.sessionId)||runs.active.has(p.sessionId))fail('RUN_ACTIVE','会话仍在处理中');
              result=request.method==='workspace.initializeGit'?{workspaceInfo:await worktrees.initialize(p)}:{snapshot:await worktrees.configure(p)};break;
            }
            case 'workspace.integrate':case 'workspace.revert':
              if(!runs.lookup(p).accepted)await plugins.prepare();result=runs.start(p,request.method==='workspace.revert'?'revert':'integrate');break;
            case 'run.read':result=runs.read(p);break;
            case 'credentials.check':await plugins.prepare();result=await check(p,(input,init)=>plugins.fetch(input,init));break;
            case 'session.resume':{
              // The snapshot is the initial event boundary. Do not await between
              // ensure, subscription and the response below: live worker events
              // must follow this one snapshot, without replaying its history.
              if(runs.mutating.has(p.sessionId)&&!store.sessions.has(p.sessionId))fail('RUN_ACTIVE','会话仍在处理中');
              const snapshot=store.ensure(p);
              subscribed.add(snapshot.sessionId);
              result={snapshot};break;
            }
            case 'session.title.generate':await plugins.prepare();result=await titles.generate(p);break;
            case 'session.title.cancel':titles.cancel(p.sessionId);result={cancelled:true};break;
            case 'session.suggestion.generate':await plugins.prepare();result=await titles.generate(p,'suggestion');break;
            case 'session.suggestion.cancel':titles.cancel(p.sessionId,'suggestion');result={cancelled:true};break;
            case 'session.title.set':titles.cancel(p.sessionId);result=store.setTitle(p);break;
            case 'session.side.ask':result=await sideChats.ask(p,socket);break;
            case 'session.side.cancel':result={cancelled:sideChats.cancel(p,socket)};break;
            case 'session.delete':titles.cancelAll(p.sessionId);result=await runs.deleteSession(p);sideChats.cancelSession(p.sessionId);subscribed.delete(p.sessionId);break;
            case 'session.list':result={sessions:store.list()};break;
            case 'session.read':result=store.snapshot(p.sessionId);break;
            case 'session.history':result={snapshot:store.snapshot(p.sessionId,p)};break;
            case 'session.navigation':result={navigation:store.navigation(p.sessionId,p)};break;
            case 'session.detail':result={detail:await store.detail(p.sessionId,p)};break;
            case 'session.changes':{
              const record = store.record(p.sessionId);
              result={changes:await record.history.changes({...p,activeRunId:record.snapshot.activeRunId})};break;
            }
            case 'session.subscribe':{
              // Resume supplies an authoritative bounded page, then live events.
              subscribed.add(p.sessionId);result={snapshot:store.snapshot(p.sessionId)};break;
            }
            case 'session.unsubscribe':subscribed.delete(p.sessionId);result={unsubscribed:true};break;
            case 'session.model.set':{
              runs.isBusy();
              if(runs.active.has(p.sessionId)||runs.recovering.has(p.sessionId)||runs.mutating.has(p.sessionId))fail('RUN_ACTIVE','The chat is still running.');
              result=store.setModel(p);break;
            }
            case 'session.resources':{const snapshot=store.snapshot(p.sessionId);result=await sessionResources({cwd:snapshot.cwd,resourceHome:scope.resourceHome,sessionDir:store.directory(snapshot.sessionId)});break;}
            case 'run.continue': case 'run.retry':titles.cancelAll(p.sessionId);if(!runs.lookup(p).accepted)await plugins.prepare();result=runs.start(p,request.method==='run.retry'?'retry':'continue');break;
            case 'run.start':titles.cancelAll(p.sessionId);if(!runs.lookup(p).accepted)await plugins.prepare();result=runs.start(p);break;
            case 'run.enqueue':result=runs.enqueue(p);break;
            case 'run.queueCancel':result=runs.cancelQueued(p);break;
            case 'run.queueSteer':result=await runs.steerQueued(p);break;
            case 'run.queueDismiss':result=runs.dismissQueued(p);break;
            case 'session.compact':titles.cancelAll(p.sessionId);if(!runs.lookup(p).accepted)await plugins.prepare();result=runs.compact(p);break;
            case 'session.fork':result=await runs.forkSessionAt(p);break;
            case 'run.lookup':result=runs.lookup(p);break;
            case 'run.stop':result=runs.stop(p);break;
            case 'server.updateStatus':result={runtimeUpdate:updateStatus()};break;
            case 'server.prepareUpdate':updateGate.begin(socket,p);result={runtimeUpdate:updateStatus()};break;
            case 'server.shutdownIfIdle':
              if(p.maintenance!==true||p.expectedPid!==process.pid)
                fail('MAINTENANCE_REQUIRED','Switching runtimes requires maintenance intent and the current process identity.');
              if(p.targetVersion!==undefined){
                if(!parseRuntimeVersion(p.targetVersion))fail('INVALID_ARGUMENT','Invalid target runtime version.');
                if(compareRuntimeVersions(p.targetVersion,VERSION)<=0)fail('UPGRADE_NOT_NEWER','The remote runtime is already current or newer. Reconnect without downgrading.');
              }
              updateGate.checkHandover(p.targetVersion);
              if(busy())fail('UPGRADE_BUSY','远端有运行中的任务或插件安装，空闲后再更新');
              closing=true;result={stopping:true};break;
            default:fail('METHOD_NOT_FOUND','远端不支持此操作');
          }
          sendFrame(socket,{v:3,id,result});
          if(closing)setImmediate(()=>{void close();});
        }catch(error){if(request?.method==='hello')subscribed.clear();sendFrame(socket,{v:3,id,error:publicError(error)});}
        finally{if(admitted)admissions--;}
      }
      // JSON escaping can expand a valid 512 KiB subscription beyond 1 MiB.
      // Match the App frame budget; individual methods retain their own limits.
      const decoder=new JsonLineDecoder(request=>{queue=queue.then(()=>{
        // Auxiliary requests must not serialize the next user prompt behind model generation.
        if(['session.title.generate','session.suggestion.generate','session.side.ask'].includes(request?.method)){void handle(request);return;}
        return handle(request);
      }).catch(()=>socket.destroy());},error=>{sendFrame(socket,{v:3,id:null,error:publicError(error)});if(error.code==='FRAME_TOO_LARGE')socket.end();},4*1024*1024);
      socket.on('data',data=>decoder.push(data));
    });
    await new Promise((resolve,reject)=>{server.once('error',reject);server.listen(paths.socket,()=>{server.off('error',reject);resolve();});});
    fs.chmodSync(paths.socket,0o600);
  }catch(error){await plugins?.close();releaseLock();throw error;}
  let closePromise;
  function close(){
    if(closePromise)return closePromise;
    closing=true;
    closePromise=(async()=>{
      sideChats.close();titles.close();await runs.shutdown();await plugins.close();
      for(const socket of sockets){socket.end();setTimeout(()=>socket.destroy(),200).unref();}
      await new Promise(resolve=>server.close(resolve));releaseLock();
      try{fs.unlinkSync(paths.socket);}catch{}
    })();return closePromise;
  }
  return {store,runs,plugins,titles,commands,paths,server,close};
}
