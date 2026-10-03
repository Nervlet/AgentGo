#!/usr/bin/env node
import fs from 'node:fs';
import net from 'node:net';
import { spawn } from 'node:child_process';
import { fileURLToPath } from 'node:url';
import { runtimePaths, runtimeArchiveSha256 } from './paths.mjs';
import { workerEnvironment, remoteEnvironment } from './environment.mjs';
import { startDaemon, VERSION } from './daemon.mjs';
const self=fileURLToPath(import.meta.url);
const args=process.argv.slice(2);
if(args[0]==='--version'){process.stdout.write(VERSION+'\n');}
else if(args[0]==='health'){process.stdout.write(JSON.stringify({version:VERSION,runtimeSha256:runtimeArchiveSha256(),node:process.versions.node,platform:process.platform,arch:process.arch,protocolVersion:3})+'\n');}
else {
  const dataIndex=args.indexOf('--data-dir');
  const environmentIndex=args.indexOf('--environment');
  const environment=environmentIndex>=0?args[environmentIndex+1]:'stable';
  const validEnvironment=['stable','dev'].includes(environment);
  const dataDir=dataIndex>=0?args[dataIndex+1]:validEnvironment?remoteEnvironment(environment).dataDir:undefined;
  if(!validEnvironment||!dataDir||!['bridge','daemon'].includes(args[0])){process.stderr.write('Usage: node src/cli.mjs bridge|daemon [--environment stable|dev] [--data-dir PATH]\n');process.exitCode=2;}
  else if(args[0]==='daemon'){
    try {const daemon=await startDaemon({dataDir,environment});if(!daemon)process.exitCode=0;else {const stop=()=>{void daemon.close().then(()=>{process.exitCode=0;});};process.on('SIGTERM',stop);process.on('SIGINT',stop);}}
    catch {process.stderr.write('Nervlet daemon could not start. Check data directory and process state.\n');process.exitCode=1;}
  } else {
    try {
      const paths=runtimePaths(dataDir);
      let socket=await connect(paths.socket).catch(()=>null);
      if(!socket){
        const child=spawn(process.execPath,[self,'daemon','--environment',environment,'--data-dir',paths.data],{detached:true,stdio:'ignore',env:workerEnvironment()});
        child.on('error',()=>{});child.unref();
        const deadline=Date.now()+10000;
        while(!socket&&Date.now()<deadline){await new Promise(resolve=>setTimeout(resolve,80));socket=await connect(paths.socket).catch(()=>null);}
      }
      if(!socket)throw Error('daemon unavailable');
      process.stdin.pipe(socket);socket.pipe(process.stdout);
      process.stdin.on('end',()=>socket.end());
      process.stdout.on('error',()=>socket.destroy());
      socket.on('error',()=>{process.stderr.write('Nervlet connection ended. Reconnect to resume.\n');process.exitCode=1;});
      socket.on('close',()=>{process.stdin.unpipe(socket);process.stdin.destroy();});
      const detach=()=>{socket.destroy();process.exitCode=0;};
      process.on('SIGTERM',detach);process.on('SIGINT',detach);
    }catch {process.stderr.write('Nervlet Remote is unavailable. Check the remote installation and data directory.\n');process.exitCode=1;}
  }
}
function connect(socketPath){return new Promise((resolve,reject)=>{const socket=net.createConnection(socketPath);const timer=setTimeout(()=>socket.destroy(Error('timeout')),1000);socket.once('connect',()=>{clearTimeout(timer);socket.off('error',reject);resolve(socket);});socket.once('error',error=>{clearTimeout(timer);socket.destroy();reject(error);});});}
