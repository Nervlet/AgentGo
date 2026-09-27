import { test, after } from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import https from 'node:https';
import { createHash } from 'node:crypto';
import { spawn, spawnSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';
const root=fileURLToPath(new URL('../..',import.meta.url));
const dir=fs.mkdtempSync(path.join(os.tmpdir(),'agentgo-cloudflare-'));
const openssl=process.env.NERVLET_TEST_OPENSSL||'/opt/homebrew/opt/openssl@3';
let built=false;
after(()=>fs.rmSync(dir,{recursive:true,force:true}));
function run(command,args){const r=spawnSync(command,args,{cwd:root,encoding:'utf8'});assert.equal(r.status,0,r.stderr||r.stdout);}
function build(){
 if(built)return;
 fs.mkdirSync(path.join(dir,'ca'));fs.mkdirSync(path.join(dir,'empty'));
 run(path.join(openssl,'bin/openssl'),['req','-x509','-newkey','rsa:2048','-nodes','-keyout',path.join(dir,'key.pem'),'-out',path.join(dir,'ca/cert.pem'),'-days','1','-subj','/CN=localhost','-addext','subjectAltName=DNS:localhost']);
 run(process.env.CXX||'clang++',['-std=c++17','-pthread','-Wall','-Wextra','-Werror','-fsanitize=address,undefined','-fno-omit-frame-pointer',
  '-Ientry/src/main/cpp','-I'+openssl+'/include','tests/ssh/cloudflare-probe.cpp','entry/src/main/cpp/ssh/WebSocketTunnel.cpp','entry/src/main/cpp/ssh/TunnelSocket.cpp',
  '-L'+openssl+'/lib','-lssl','-lcrypto','-o',path.join(dir,'probe')]);built=true;
}
function frame(op,bytes,fin=true){
 bytes=Buffer.from(bytes);const h=bytes.length<126?Buffer.from([(fin?128:0)|op,bytes.length]):Buffer.from([(fin?128:0)|op,126,bytes.length>>8,bytes.length&255]);return Buffer.concat([h,bytes]);
}
async function fixture(mode){
 build();let requests=0,pongs=0;const sockets=new Set();
 const server=https.createServer({key:fs.readFileSync(path.join(dir,'key.pem')),cert:fs.readFileSync(path.join(dir,'ca/cert.pem'))});
 server.on('secureConnection',s=>{sockets.add(s);s.on('error',()=>{});s.on('close',()=>sockets.delete(s));});
 server.on('upgrade',(req,socket,head)=>{
  requests++;assert.equal(req.headers['cf-access-client-id'],'fixture.access');assert.equal(req.headers['cf-access-client-secret'],'synthetic-secret-never-log');assert.equal(req.url,'/');
  if(mode==='redirect'){socket.end('HTTP/1.1 302 Found\r\nLocation: https://localhost:'+server.address().port+'/secret-target\r\nContent-Length: 0\r\n\r\n');return;}
  if(mode==='denied'){socket.end('HTTP/1.1 403 Forbidden\r\nContent-Length: 0\r\n\r\n');return;}
  const accept=createHash('sha1').update(req.headers['sec-websocket-key']+'258EAFA5-E914-47DA-95CA-C5AB0DC85B11').digest('base64');
  socket.write('HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: keep-alive, Upgrade\r\nSec-WebSocket-Accept: '+(mode==='bad-accept'?'invalid':accept)+'\r\n\r\n');
  if(mode==='masked'){socket.write(Buffer.from([0x82,0x80,1,2,3,4]));return;}
  if(mode==='oversize'){socket.write(Buffer.from([0x82,127,0,0,0,0,0,32,0,0]));return;}
  if(mode==='close'){socket.write(frame(8,Buffer.from([3,232])));return;}
  let buffer=head;
  const consume=()=>{
   while(buffer.length>=2){let length=buffer[1]&127,h=2;if(length===126){if(buffer.length<4)return;length=buffer.readUInt16BE(2);h=4;}else if(length===127){if(buffer.length<10)return;length=Number(buffer.readBigUInt64BE(2));h=10;}
    assert.ok(buffer[1]&128,'all client frames must be masked');if(buffer.length<h+4+length)return;
    const mask=buffer.subarray(h,h+4),bytes=Buffer.from(buffer.subarray(h+4,h+4+length));for(let i=0;i<bytes.length;i++)bytes[i]^=mask[i%4];const op=buffer[0]&15;buffer=buffer.subarray(h+4+length);
    if(op===10){pongs++;continue;}if(op===9){socket.write(frame(10,bytes));continue;}if(op===8)return;
    assert.equal(op,2);const mid=Math.floor(bytes.length/2);
    // Binary fragments, an interleaved ping, and deliberately split TCP writes.
    const reply=Buffer.concat([frame(2,bytes.subarray(0,mid),false),frame(9,'ping'),frame(0,bytes.subarray(mid))]);
    socket.write(reply.subarray(0,1));socket.write(reply.subarray(1));
   }
  };socket.on('data',bytes=>{buffer=Buffer.concat([buffer,bytes]);consume();});consume();
 });
 await new Promise(resolve=>server.listen(0,'127.0.0.1',resolve));
 return {port:server.address().port,get requests(){return requests;},get pongs(){return pongs;},async close(){for(const s of sockets)s.destroy();await new Promise(resolve=>server.close(resolve));}};
}
async function probe(f,{hostname='localhost',ca='ca',mode='echo'}={}){
 const child=spawn(path.join(dir,'probe'),[hostname,String(f.port),path.join(dir,ca),mode],{cwd:root,env:{...process.env,ASAN_OPTIONS:process.platform==='darwin'?'detect_leaks=0':'detect_leaks=1'}});
 let out='',err='';child.stdout.on('data',b=>out+=b);child.stderr.on('data',b=>err+=b);
 const timer=setTimeout(()=>child.kill('SIGKILL'),15000);
 const code=await new Promise((resolve,reject)=>{child.on('error',reject);child.on('exit',resolve);});clearTimeout(timer);
 assert.ok(!err.includes('synthetic-secret-never-log'));assert.ok(!err.includes('fixture.access'));assert.doesNotMatch(err,/AddressSanitizer|runtime error:/);
 return{code,out,err};
}
test('production WSS carrier validates TLS/Upgrade and streams binary SSH bytes with fragmentation + ping',async()=>{
 const f=await fixture('echo');try{const r=await probe(f);assert.equal(r.code,0,r.err);assert.match(r.out,/binary-roundtrip-ok/);assert.equal(f.requests,1);assert.ok(f.pongs>0);}finally{await f.close();}
});
for(const mode of ['redirect','denied','bad-accept','masked','oversize','close'])test('production WSS fails closed: '+mode,async()=>{
 const f=await fixture(mode);try{const r=await probe(f);assert.notEqual(r.code,0);assert.equal(f.requests,1,'never follow redirects or retry another transport');assert.match(r.err,/Cloudflare/);}finally{await f.close();}
});
for(const options of [{hostname:'127.0.0.1'},{ca:'empty'}])test('TLS rejects wrong hostname/untrusted root before sending Access credentials '+JSON.stringify(options),async()=>{
 const f=await fixture('echo');try{const r=await probe(f,options);assert.notEqual(r.code,0);assert.match(r.err,/TLS/);assert.equal(f.requests,0);}finally{await f.close();}
});
