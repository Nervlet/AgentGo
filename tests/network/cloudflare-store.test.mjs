import { test } from 'node:test';
import assert from 'node:assert/strict';
import { createCipheriv, createDecipheriv, randomBytes } from 'node:crypto';
import { loadEts } from '../helpers/ets-loader.mjs';
import { cloudflareModels } from '../helpers/cloudflare-harness.mjs';
function setup(){
 const files=new Map(),dirs=new Set(),key=randomBytes(32);let writes=0;
 class Cipher {
  async seal(id,text){const nonce=randomBytes(12),c=createCipheriv('aes-256-gcm',key,nonce);c.setAAD(Buffer.from(id));const bytes=Buffer.concat([c.update(text,'utf8'),c.final(),c.getAuthTag()]);return{nonce:nonce.toString('base64'),ciphertext:bytes.toString('base64')};}
  async open(record){const bytes=Buffer.from(record.ciphertext,'base64'),d=createDecipheriv('aes-256-gcm',key,Buffer.from(record.nonce,'base64'));d.setAAD(Buffer.from(record.info.id));d.setAuthTag(bytes.subarray(-16));return Buffer.concat([d.update(bytes.subarray(0,-16)),d.final()]).toString('utf8');}
 }
 const {DeviceCloudflareStore}=loadEts('entry/src/main/ets/core/cloudflare/CloudflareStore.ets',{
  '@kit.CoreFileKit':{fileIo:{accessSync:p=>dirs.has(p),mkdirSync:p=>dirs.add(p)}},
  '../credentials/HuksCredentialCipher':{HuksCredentialCipher:Cipher},'../credentials/DeviceCredentialStorage':{DeviceCredentialStorage:class{}},
  '../storage/SettingsFile':{readSettingsFile:(p,max)=>{const value=files.get(p);if(value?.length>max)throw Error('too large');return value;},writeSettingsFile:(p,text)=>{writes++;files.set(p,text);}},
  './CloudflareModels':cloudflareModels
 });
 return{store:new DeviceCloudflareStore({filesDir:'/sandbox'}),files,get writes(){return writes;}};
}
const value={enabled:true,hostname:'ssh.example.com',clientId:'synthetic-access-id',clientSecret:'synthetic-token-secret',revision:4};
const location='/sandbox/cloudflare-tunnel/host-a.json';
test('Cloudflare storage seals both token fields and origin, and binds ciphertext to the host identity',async()=>{
 const h=setup();await h.store.save('host-a',value);const stored=h.files.get(location);
 for(const secret of [value.clientId,value.clientSecret,value.hostname])assert.ok(!stored.includes(secret));
 assert.deepEqual(JSON.parse(JSON.stringify(await h.store.load('host-a'))),value);
 h.files.set('/sandbox/cloudflare-tunnel/host-b.json',stored);await assert.rejects(h.store.load('host-b'),/损坏/);
 const copied=JSON.parse(stored);copied.record.info.id='cloudflare-host-b';h.files.set('/sandbox/cloudflare-tunnel/host-b.json',JSON.stringify(copied));
 await assert.rejects(h.store.load('host-b'),/解密|损坏/);assert.equal(h.writes,1);
});
test('absent configuration is disabled; corrupt, swapped and oversized files never become defaults',async()=>{
 const h=setup();assert.equal((await h.store.load('host-a')).enabled,false);
 for(const text of ['{','null','{}',JSON.stringify({format:2,record:{}}),'x'.repeat(40001)]){
  h.files.set(location,text);await assert.rejects(h.store.load('host-a'));assert.equal(h.writes,0);assert.equal(h.files.get(location),text);
 }
 await assert.rejects(h.store.save('../escape',value));assert.equal(h.writes,0);
});
test('a vault/host lifecycle guard is rechecked after encryption and before the atomic commit',async()=>{
 const h=setup();await h.store.save('host-a',value);const before=h.files.get(location);
 await assert.rejects(h.store.save('host-a',{...value,revision:5},()=>{throw Error('revoked');}),/revoked/);
 assert.equal(h.writes,1);assert.equal(h.files.get(location),before);
});
