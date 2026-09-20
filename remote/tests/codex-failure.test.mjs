import test from 'node:test';
import assert from 'node:assert/strict';
import {createCodexFailureTracker} from '../src/codex-failure.mjs';
for(const [status,body,code] of [
 [401,'private upstream body','AUTH_FAILED'],[403,'denied','PROVIDER_FORBIDDEN'],
 [429,'private quota data','PROVIDER_RATE_LIMIT'],[503,'private server body','PROVIDER_UNAVAILABLE'],
 [200,'You have hit your ChatGPT usage limit','PROVIDER_RATE_LIMIT'],
 [200,'fetch failed: ECONNRESET','NETWORK_ERROR'],[0,'Codex SSE response headers timed out after 30000ms','NETWORK_ERROR'],
 [0,'Codex 登录已过期，请在手机刷新授权后重试','CREDENTIAL_EXPIRED'],
 [400,'context_length_exceeded','CONTEXT_LIMIT'],[200,'unknown upstream body','PROVIDER_ERROR']
])test('Codex failure '+status+' maps safely to '+code,()=>{
 const tracker=createCodexFailureTracker();tracker.response(status);
 const error=tracker.classify(body+' bearer-secret account-private https://private.example/path');
 assert.equal(error.code,code);
 assert.doesNotMatch(error.message,/bearer-secret|account-private|private.example|upstream/);
 if(!['AUTH_FAILED','CREDENTIAL_EXPIRED'].includes(code))assert.doesNotMatch(error.message,/重新登录|刷新授权/);
});
test('a recovered HTTP response and each new model turn replace stale errors',()=>{
 const tracker=createCodexFailureTracker();tracker.response(401);tracker.response(200);
 assert.equal(tracker.classify('socket closed').code,'NETWORK_ERROR');
 tracker.response(429);tracker.reset();assert.equal(tracker.classify('unknown').code,'PROVIDER_ERROR');
});
