import { createWorkerRun } from './worker-runtime.mjs';
let task,started=false,stopping=false,disconnectTimer,integration;
process.umask(0o077);
function send(message){if(process.connected)process.send(message,()=>{});}
function stop(){stopping=true;integration?.reject(new Error('Stopped'));integration=undefined;void task?.stop().catch(()=>{});}
process.on('message',async message=>{
  if(message?.type==='start'&&!started){
    started=true;
    task=createWorkerRun(message,send,{integrate:receipt=>new Promise((resolve,reject)=>{integration={resolve,reject};send({type:'integration.ready',receipt});})});
    if(stopping)void task.stop();
    const error=await task.run();
    if(disconnectTimer)clearTimeout(disconnectTimer);
    if(process.connected)process.send({type:'end',...(error?{error}:{})},()=>process.exit(0));
    else process.exit(0);
  }else if(message?.type==='stop')stop();
  else if(message?.type==='integration.result'){integration?.resolve();integration=undefined;}
  else if(message?.type==='integration.repair'&&integration){
    try{const receipt=await task.repairIntegration(message.prompt);send({type:'integration.repaired',id:message.id,receipt});}
    catch{send({type:'integration.repaired',id:message.id,error:'合入修复未完成，改动已保留'});}
  }
  else if(message?.type==='enqueue')void task?.enqueue(message.item);
  else if(message?.type==='queueCancel')void task?.cancel(message.requestId);
  else if(message?.type==='queueSteer'){
    const moved=await task?.steer(message.requestId);
    send({type:'queueSteered',requestId:message.requestId,moved:moved===true});
  }
});
process.on('disconnect',()=>{
  // A phone only disconnects the bridge. Losing daemon IPC means its state authority died.
  stop();disconnectTimer=setTimeout(()=>{try{process.kill(-process.pid,'SIGKILL');}catch{process.exit(1);}},3000);
  if(!started)process.exit(0);
});
process.on('SIGTERM',stop);process.on('SIGINT',stop);
process.on('uncaughtException',()=>{send({type:'end',error:{code:'WORKER_ERROR',message:'Agent 执行进程异常，请核对已完成的操作'}});process.exit(1);});
process.on('unhandledRejection',()=>{send({type:'end',error:{code:'WORKER_ERROR',message:'Agent 执行进程异常，请核对已完成的操作'}});process.exit(1);});
