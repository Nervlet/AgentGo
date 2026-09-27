import { test } from 'node:test';
import assert from 'node:assert/strict';
import { loadEts } from '../helpers/ets-loader.mjs';
const { RoutedSshTransport } = loadEts('entry/src/main/ets/core/ssh/RoutedSshTransport.ets');
const { PortForwarding } = loadEts('entry/src/main/ets/core/forwarding/PortForwarding.ets');

test('ports runtime uses the shared routed transport for creation, trust, authentication, polling and teardown',async()=>{
 const calls=[],resolved=[];let transport,handle,access=0;
 const native={createForward(...args){calls.push(['createForward',...args]);return 101;},
  pollData(id){calls.push(['pollData',id]);return{phase:'verify',fingerprint:'original-host'};},
  trust(...args){calls.push(['trust',...args]);return true;},authenticate(...args){calls.push(['authenticate',...args]);return true;},
  close(id){calls.push(['close',id]);return true;}};
 const routed=new RoutedSshTransport(native,async id=>{resolved.push(id);return{hostname:'ssh.example.com',clientId:'synthetic-id',clientSecret:'synthetic-secret',caDirectory:'/system/ca'};});
 const {PortForwardRuntime}=loadEts('entry/src/main/ets/core/forwarding/PortForwardRuntime.ets',{
  '../ssh/SshCore':{nativeSshForwardTransport:()=>routed},
  '../ssh/SshExecChannel':{SshExecChannel:class{constructor(value){transport=value;}async open(host,command){handle=transport.createExec(host.hostname,host.port,command,host.id);}close(){transport.close(handle);}}},
  '../ssh/KnownHostsStore':{KnownHostsStore:class{}},'../credentials/CredentialRuntime':{CredentialRuntime:{connections:()=>({})}},
  '../storage/SettingsFile':{readSettingsFile:()=>undefined,writeSettingsFile(){}},'./PortForwarding':{PortForwarding}
 });
 PortForwardRuntime.configure({filesDir:'/sandbox'},()=>access++);
 const manager=PortForwardRuntime.manager();manager.setHosts([{id:'ssh-a',name:'Mac',hostname:'private-mac',port:2222,username:'me',authentication:'password'}]);
 manager.save({id:'rule-a',hostId:'ssh-a',name:'Web',direction:'local',bindAddress:'127.0.0.1',listenPort:8080,targetHost:'localhost',targetPort:80});
 await manager.start('rule-a');assert.equal(access,1);assert.deepEqual(resolved,['ssh-a']);
 assert.deepEqual(calls[0],['createForward','private-mac',2222,'local','127.0.0.1',8080,'localhost',80,'ssh.example.com','synthetic-id','synthetic-secret','/system/ca']);
 assert.equal(transport.pollData(handle).fingerprint,'original-host');transport.trust(handle,'original-host');transport.authenticate(handle,'me','password','ssh-password','');
 assert.ok(calls.slice(1).every(call=>call[1]===101));assert.equal(transport.writeBytes(handle,new ArrayBuffer(1)),false);assert.equal(transport.finishInput(handle),false);
 PortForwardRuntime.dispose();assert.deepEqual(calls.at(-1),['close',101]);
});
