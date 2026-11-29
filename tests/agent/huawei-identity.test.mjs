import assert from 'node:assert/strict';
import {test} from 'node:test';
import {loadEts} from '../helpers/ets-loader.mjs';
const model=loadEts('entry/src/main/ets/core/identity/HuaweiIdentity.ets');
const now=1800000000000;
const encode=value=>Buffer.from(JSON.stringify(value)).toString('base64url');
const jwt=(claims={},header={})=>encode({alg:'RS256',kid:'key',...header})+'.'+encode({iss:'https://accounts.huawei.com',aud:'app',sub:'subject',openid:'open',nonce:'nonce',iat:now/1000,exp:now/1000+3600,...claims})+'.c2ln';
const parse=(token=jwt())=>model.parseHuaweiToken(token,'nonce','app',value=>Buffer.from(value,'base64url').toString(),now);
function fixture({consented=false,authorize,verify}={}){
 let wall=now,mono=1000,random=0,stored=consented,failWrite=false;
 const calls=[],views=[],timers=new Map();let timer=0;
 const {HuaweiIdentity}=loadEts('entry/src/main/ets/core/identity/HuaweiIdentity.ets',{}, {
  setTimeout:(fn)=>{timers.set(++timer,fn);return timer;},clearTimeout:id=>timers.delete(id)
 });
 const driver={authorize:async(interactive,state,nonce)=>{calls.push({interactive,state,nonce});return authorize?authorize(interactive,state,nonce):
  {state,idToken:'PRIVATE_ID_TOKEN',openID:'open',unionID:'subject'};},verify:async(token,nonce)=>verify?verify(token,nonce):
  {subject:'subject',openID:'open',expiresAt:wall+3600000}};
 const identity=new HuaweiIdentity(driver,{read:()=>stored,write:value=>{if(failWrite)throw Error('disk full');stored=value;}},
  {now:()=>wall,monotonic:()=>mono},()=>String(++random),view=>views.push(view));
 return {identity,calls,views,timers,get stored(){return stored;},set failWrite(value){failWrite=value;},advance:ms=>{wall+=ms;mono+=ms;},rollback:ms=>{wall-=ms;}};
}
test('JWT policy binds audience, issuer, nonce, time and identity without accepting unsigned or foreign algorithms',()=>{
 assert.equal(parse().claims.sub,'subject');
 for(const claim of [{iss:'https://evil.example'},{aud:'other-app'},{azp:'other-app'},{nonce:'replayed'},{sub:''},{openid:''},
  {exp:now/1000-1},{iat:now/1000+120},{iat:0},{exp:now/1000+999999}])assert.throws(()=>parse(jwt(claim)));
 for(const header of [{alg:'none'},{alg:'HS256'},{alg:'PS256'},{kid:''},{crit:['jku']}])assert.throws(()=>parse(jwt({},header)));
 assert.throws(()=>parse('invalid'));assert.throws(()=>parse('e30.e30.c2ln'));
});
test('sign-in verifies SDK state and identity and persists consent only, not credentials',async()=>{
 const h=fixture();assert.throws(()=>h.identity.access(),e=>e.code==='APP_SIGN_IN_REQUIRED');
 await h.identity.signIn();assert.equal(h.identity.snapshot().phase,'signedIn');assert.equal(h.stored,true);
 assert.doesNotThrow(()=>h.identity.access()());assert.equal(h.calls[0].interactive,true);
 assert.ok(!JSON.stringify(h.views).includes('PRIVATE_ID_TOKEN'));assert.ok(!JSON.stringify(h.views).includes('subject'));
 h.identity.dispose();
});
test('SDK state mismatch and unsigned identity mismatch never grant access',async()=>{
 for(const authorize of [async()=>({state:'wrong',idToken:'token',openID:'open',unionID:'subject'}),
  async(_i,state)=>({state,idToken:'token',openID:'wrong-open',unionID:'subject'})]){
  const h=fixture({authorize});await h.identity.signIn();assert.equal(h.identity.snapshot().phase,'signedOut');assert.equal(h.stored,false);
  assert.throws(()=>h.identity.access());h.identity.dispose();
 }
});
test('concurrent clicks share one SDK call; signing out invalidates pending replies and dispatch permissions',async()=>{
 let resolve;const h=fixture({authorize:(_i,state)=>new Promise(r=>{resolve=()=>r({state,idToken:'token',openID:'open',unionID:'subject'});})});
 const first=h.identity.signIn(),second=h.identity.signIn();await Promise.resolve();h.identity.signOut();resolve();await Promise.all([first,second]);
 assert.equal(h.calls.length,1,'a pending click must not reopen authorization after sign-out');
 assert.equal(h.stored,false);h.identity.dispose();
});
test('expired credentials remain invalid after wall-clock rollback and old dispatch guards cannot survive logout',async()=>{
 const h=fixture();await h.identity.signIn();const access=h.identity.access();h.advance(3600001);h.rollback(7200000);
 assert.throws(access);h.identity.signOut();assert.throws(access);assert.equal(h.stored,false);h.identity.dispose();
});
test('restore is silent, consent alone is not proof, and rejected verification does not enable AI',async()=>{
 const h=fixture({consented:true,verify:async()=>{throw new model.IdentityVerificationError();}});
 h.identity.foreground(true);assert.throws(()=>h.identity.access());await new Promise(r=>setImmediate(r));
 assert.equal(h.calls[0].interactive,false);assert.equal(h.identity.snapshot().phase,'signedOut');h.identity.dispose();
});
test('cancel is quiet, SDK failures are sanitized, and persistence failures do not grant a session',async()=>{
 for(const code of [1001502012,1001502005,1001500001]){
  const h=fixture({authorize:async()=>{throw Object.assign(Error('SECRET_SERVER_BODY'),{code});}});await h.identity.signIn();
  assert.equal(h.identity.snapshot().phase,'signedOut');assert.equal(h.identity.snapshot().failure,code===1001502012?'':code===1001500001?'configuration':'network');
  assert.ok(!JSON.stringify(h.views).includes('SECRET'));h.identity.dispose();
 }
 const h=fixture();h.failWrite=true;await h.identity.signIn();assert.equal(h.identity.snapshot().failure,'storage');assert.throws(()=>h.identity.access());h.identity.dispose();
});

test('welcome and startup restore are explicit launch states, not transient workbench banners',async()=>{
 const fresh=fixture();assert.equal(fresh.identity.snapshot().entry,'welcome');await fresh.identity.signIn();
 assert.equal(fresh.identity.snapshot().entry,'workbench');fresh.identity.signOut();assert.equal(fresh.identity.snapshot().entry,'welcome');
 const returning=fixture({consented:true});assert.equal(returning.identity.snapshot().entry,'restoring');
 fresh.identity.dispose();returning.identity.dispose();
});
test('a background network failure retains verified permissions until actual expiry, without a signed-out flash',async()=>{
 let failing=false;
 const h=fixture({authorize:async(_interactive,state)=>{
  if(failing)throw Object.assign(Error('network'),{code:1001502005});
  return {state,idToken:'token',openID:'open',unionID:'subject'};
 }});
 await h.identity.signIn();const guard=h.identity.access();const count=h.views.length;failing=true;h.identity.foreground(true);
 assert.doesNotThrow(guard);await new Promise(r=>setImmediate(r));assert.doesNotThrow(guard);
 assert.ok(h.views.slice(count).every(v=>v.phase==='signedIn'&&v.entry==='workbench'));
 h.advance(3600001);assert.throws(guard);h.identity.dispose();
});
test('an offline returning user can read the workbench, but consent alone never authorizes an AI request',async()=>{
 const h=fixture({consented:true,authorize:async()=>{throw Object.assign(Error('offline'),{code:1001502005});}});
 h.identity.foreground(true);await new Promise(r=>setImmediate(r));
 assert.equal(h.identity.snapshot().entry,'workbench');assert.equal(h.identity.snapshot().phase,'signedOut');
 assert.throws(()=>h.identity.access());h.identity.dispose();
});
test('send shares the foreground restore and only becomes ready after valid proof',async()=>{
 let complete;
 const h=fixture({consented:true,authorize:(_interactive,state)=>new Promise(resolve=>{
  complete=()=>resolve({state,idToken:'token',openID:'open',unionID:'subject'});
 })});
 h.identity.foreground(true);
 const first=h.identity.restoreForSend(),second=h.identity.restoreForSend();await Promise.resolve();
 assert.equal(h.calls.length,1);assert.equal(h.calls[0].interactive,false);assert.throws(()=>h.identity.access());
 complete();assert.deepEqual(await Promise.all([first,second]),['ready','ready']);assert.doesNotThrow(()=>h.identity.access()());
 h.identity.dispose();
});

test('send distinguishes expired authorization from offline and never starts interactive authorization on its own',async()=>{
 for(const [code,expected] of [[1001502001,'signIn'],[1001502002,'signIn'],[1001502005,'network']]){
  const h=fixture({consented:true,authorize:async()=>{throw Object.assign(Error('fixture'),{code});}});
  assert.equal(await h.identity.restoreForSend(),expected);assert.equal(h.calls.length,1);assert.equal(h.calls[0].interactive,false);
  assert.throws(()=>h.identity.access());h.identity.dispose();
 }
 const empty=fixture();assert.equal(await empty.identity.restoreForSend(),'signIn');assert.equal(empty.calls.length,0);empty.identity.dispose();
});

test('a timed-out send does not inherit a later refresh and never opens interactive login',async()=>{
 let complete;
 const h=fixture({consented:true,authorize:(_interactive,state)=>new Promise(resolve=>{
  complete=()=>resolve({state,idToken:'token',openID:'open',unionID:'subject'});
 })});
 const attempt=h.identity.restoreForSend();await Promise.resolve();
 const timeout=[...h.timers.values()][0];timeout();assert.equal(await attempt,'network');assert.throws(()=>h.identity.access());
 const retry=h.identity.restoreForSend();complete();assert.equal(await retry,'ready');assert.equal(h.calls.length,1);
 h.identity.dispose();
});

test('cancelled reauthorization cannot grant access or reopen the page on a late successful verification',async()=>{
 let finish,entered;const started=new Promise(r=>{entered=r;});
 const h=fixture({verify:()=>{entered();return new Promise(r=>{finish=r;});}});
 const signIn=h.identity.signIn();await started;h.identity.cancelSignIn();
 finish({subject:'subject',openID:'open',expiresAt:now+3600000});await signIn;
 assert.equal(h.identity.snapshot().phase,'signedOut');assert.equal(h.stored,false);assert.throws(()=>h.identity.access());h.identity.dispose();
});
