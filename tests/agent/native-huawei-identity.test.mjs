import assert from 'node:assert/strict';
import {test} from 'node:test';
import {generateKeyPairSync,createPublicKey,sign,verify,constants} from 'node:crypto';
import {loadEts} from '../helpers/ets-loader.mjs';
const model=loadEts('entry/src/main/ets/core/identity/HuaweiIdentity.ets');
const pair=generateKeyPairSync('rsa',{modulusLength:2048});const publicJwk=pair.publicKey.export({format:'jwk'});
const key={...publicJwk,kid:'fixture-key',alg:'RS256',use:'sig'};
function fixture(){
 const requests=[];let claims={},fetches=0,badSignature=false,cancelled=false,keys=[key],sdkState;
 const encode=value=>Buffer.from(JSON.stringify(value)).toString('base64url');
 const token=nonce=>{const body=encode({kid:key.kid,alg:'RS256'})+'.'+encode({iss:'https://accounts.huawei.com',aud:'client-id',
  sub:'union-id',openid:'open-id',iat:Math.floor(Date.now()/1000),exp:Math.floor(Date.now()/1000)+3600,nonce,...claims});
  return body+'.'+sign('sha256',Buffer.from(body),pair.privateKey).toString('base64url');};
 const {NativeHuaweiIdentity}=loadEts('entry/src/main/ets/core/identity/NativeHuaweiIdentity.ets',{
  './HuaweiIdentity':model,
  '@kit.AbilityKit':{bundleManager:{BundleFlag:{GET_BUNDLE_INFO_WITH_HAP_MODULE:1},getBundleInfoForSelfSync:()=>({hapModulesInfo:[{name:'entry',metadata:[]}]})}},
  '@kit.AccountKit':{authentication:{IdTokenSignAlgorithm:{RS256:2},HuaweiIDProvider:class{createAuthorizationWithHuaweiIDRequest(){return{};}},
   AuthenticationController:class{async executeRequest(request){requests.push(request);return {state:sdkState??request.state,
    data:{openID:'open-id',unionID:'union-id',idToken:token(request.nonce)}};}}}},
  '@kit.ArkTS':{util:{Base64Helper:class{decodeSync(value){return new Uint8Array(Buffer.from(value,'base64'));}},
   TextDecoder:class{decodeToString(value){return new TextDecoder('utf-8',{fatal:true}).decode(value);}},TextEncoder:class{encodeInto(value){return new TextEncoder().encode(value);}}}},
  '@kit.CryptoArchitectureKit':{cryptoFramework:{AsyKeySpecType:{COMMON_PARAMS_SPEC:1,PUBLIC_KEY_SPEC:2},
   createAsyKeyGeneratorBySpec(spec){const toBase64=value=>Buffer.from(value.toString(16),'hex').toString('base64url');
    return {generatePubKey:async()=>createPublicKey({key:{kty:'RSA',n:toBase64(spec.params.n),e:'AQAB'},format:'jwk'})};},
   createVerify(algorithm){assert.equal(algorithm,'RSA2048|PKCS1|SHA256');let publicKey;
    return {init:async value=>{publicKey=value;},verify:async(data,signature)=>!badSignature&&verify('sha256',data.data,publicKey,signature.data)};}}},
  '@kit.RemoteCommunicationKit':{rcp:{Request:class{constructor(...args){this.args=args;}},createSession:()=>({cancel(){cancelled=true;},close(){},async fetch(request){
   fetches++;assert.equal(request.args[0],'https://oauth-login.cloud.huawei.com/oauth2/v3/certs');
   const config=request.args[6];assert.equal(config.proxy,'no-proxy');assert.equal(config.transfer.autoRedirect,false);
   const body=Buffer.from(JSON.stringify({keys}));config.tracing.httpEventsHandler.onDataReceive(body.buffer.slice(body.byteOffset,body.byteOffset+body.length));
   return {statusCode:200};}})}}
 },{canIUse:()=>true});
 const native=new NativeHuaweiIdentity({applicationInfo:{name:'com.nervlet.agentgo.dev'},resourceManager:{getRawFileContentSync:()=>
  Buffer.from(JSON.stringify({appId:'client-id',packageName:'com.nervlet.agentgo.dev'}))}});
 return {native,requests,token,get fetches(){return fetches;},set claims(value){claims=value;},set badSignature(value){badSignature=value;},set keys(value){keys=value;}};
}
test('native authorization requests identity only and verifies a real signed token without a client secret',async()=>{
 const h=fixture();const reply=await h.native.authorize(true,'state','nonce');assert.deepEqual(Array.from(h.requests[0].scopes),['openid']);
 assert.deepEqual(Array.from(h.requests[0].permissions),['idtoken']);assert.equal(h.requests[0].forceAuthorization,true);
 const result=await h.native.verify(reply.idToken,'nonce');assert.equal(result.subject,'union-id');assert.equal(result.openID,'open-id');
 await h.native.verify(h.token('new-nonce'),'new-nonce');assert.equal(h.fetches,1,'public keys may be reused, not credentials');
 assert.ok(!JSON.stringify(h.requests).includes('client_secret'));
});
test('foreign audience, bad signature, unknown key and key confusion fail closed',async()=>{
 for(const change of [h=>{h.claims={aud:'stable-app'};},h=>{h.badSignature=true;},h=>{h.keys=[{...key,kid:'other'}];},
  h=>{h.keys=[{...key,alg:'HS256'}];},h=>{h.keys=[key,key];},h=>{h.keys=[{...key,e:'Aw'}];}]){
  const h=fixture();change(h);await assert.rejects(h.native.verify(h.token('nonce'),'nonce'));
 }
});
