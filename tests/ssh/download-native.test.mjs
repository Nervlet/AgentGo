import test from 'node:test';
import assert from 'node:assert/strict';
import { existsSync } from 'node:fs';
import { mkdtemp, readFile, writeFile, mkdir, rm, symlink } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import path from 'node:path';
import { spawn, spawnSync } from 'node:child_process';
import { once } from 'node:events';
const root=path.resolve(import.meta.dirname,'../..'),python=process.env.NERVLET_TEST_PYTHON||path.join(root,'.ssh-test/venv/bin/python');
const openssl=process.env.NERVLET_TEST_OPENSSL||'/opt/homebrew/opt/openssl@3';
const source=path.join(root,'.native-deps/libssh2-8e181e7a8e2ded832be63d2e0749d8ff8dc26cd6/include');
const library=path.join(root,'.ssh-test/libssh2-mac/src/libssh2.a');
const available=process.platform==='darwin'&&existsSync(python)&&existsSync(library);
let compiled;
async function probe(){
 if(!compiled)compiled=(async()=>{const dir=await mkdtemp(path.join(tmpdir(),'agentgo-download-probe-')),file=path.join(dir,'probe');
  const files=['tests/ssh/download-probe.cpp','entry/src/main/cpp/ssh/Session.cpp','entry/src/main/cpp/ssh/Download.cpp','entry/src/main/cpp/ssh/TextFile.cpp','entry/src/main/cpp/ssh/Forwarding.cpp','entry/src/main/cpp/ssh/WebSocketTunnel.cpp','entry/src/main/cpp/ssh/TunnelSocket.cpp'];
  const result=spawnSync('/usr/bin/clang++',['-std=c++17','-pthread','-fsanitize=address,undefined','-fno-omit-frame-pointer','-Ientry/src/main/cpp','-I'+source,'-I'+openssl+'/include',...files,library,'-L'+openssl+'/lib','-lssl','-lcrypto','-o',file],{cwd:root,encoding:'utf8'});
  assert.equal(result.status,0,result.stderr);return{dir,file};})();return compiled;
}
test.after(async()=>{if(compiled){const p=await compiled;await rm(p.dir,{recursive:true,force:true});}});
async function fixture(t){
 const dir=await mkdtemp(path.join(tmpdir(),'agentgo-download-files-'));let child;
 t.after(async()=>{if(child?.exitCode===null){const stopped=once(child,'exit');child.kill();await stopped;}await rm(dir,{recursive:true,force:true});});
 const bytes=Buffer.alloc(3*1024*1024+17);for(let i=0;i<bytes.length;i++)bytes[i]=i%256;
 const name="空 格'\n$(touch nope).bin";await writeFile(path.join(dir,name),bytes);await writeFile(path.join(dir,'empty'),Buffer.alloc(0));
 for(const n of ['denied','disconnect','changed'])await writeFile(path.join(dir,n),bytes);
 await symlink(name,path.join(dir,'link'));await mkdir(path.join(dir,'directory'));
 child=spawn(python,[path.join(root,'tests/ssh/download-fixture.py'),dir],{stdio:['ignore','ignore','pipe']});let errors='';child.stderr.on('data',b=>errors+=b);
 let meta;for(let n=0;n<100;n++){try{meta=JSON.parse(await readFile(path.join(dir,'server.json'),'utf8'));break;}catch{}if(child.exitCode!==null)throw Error(errors);await new Promise(r=>setTimeout(r,30));}
 assert.ok(meta,errors||'fixture timed out');return{dir,meta,bytes,name};
}
for(const kind of ['binary','empty','link','directory','missing','denied','changed','disconnect','cancel'])test('native SFTP download: '+kind,{skip:!available?'requires native probes and NERVLET_TEST_PYTHON with asyncssh':false,timeout:40000},async t=>{
 const p=await probe(),f=await fixture(t),output=path.join(f.dir,'result');
 const mode=['directory','missing','denied','changed','disconnect'].includes(kind)?'error':kind==='cancel'?'cancel':'ok';
 const name=['binary','cancel'].includes(kind)?f.name:kind;
 const child=spawn(p.file,[String(f.meta.port),f.meta.fingerprint,path.join(f.dir,'password'),'/'+name,output,mode,kind==='binary'?'slow':'normal'],{env:{...process.env,ASAN_OPTIONS:'detect_leaks=0'},stdio:['ignore','pipe','pipe']});
 let out='',err='';child.stdout.on('data',b=>out+=b);child.stderr.on('data',b=>err+=b);const [code,signal]=await once(child,'exit');assert.equal(code,0,out+err+String(signal));assert.doesNotMatch(err,/AddressSanitizer|runtime error:/);
 if(mode==='ok')assert.deepEqual(await readFile(output),kind==='empty'?Buffer.alloc(0):f.bytes);
 assert.equal(existsSync(path.join(f.dir,'nope')),false);
});
