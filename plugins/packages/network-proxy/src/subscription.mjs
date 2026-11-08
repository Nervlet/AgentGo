import {execFile} from 'node:child_process';
import {fileURLToPath} from 'node:url';
import {parseDocument} from 'yaml';
import {subscriptionNodes,MAX_SUBSCRIPTION_BYTES,reject} from './config.mjs';
const parserPath=fileURLToPath(new URL('../../../../bin/agentgo-subscription',import.meta.url));

/** Decode locally using the same pinned Mihomo converter as the phone. */
export async function normalizeSubscription(content,{executable=parserPath}={}) {
 if(typeof content!=='string'||!content||Buffer.byteLength(content)>MAX_SUBSCRIPTION_BYTES)reject('INVALID_SUBSCRIPTION','请填写配置内容，大小不超过 512 KiB');
 const canonical=text=>JSON.stringify({proxies:subscriptionNodes(text)});
 const document=parseDocument(content,{uniqueKeys:true,maxAliasCount:20});
 // YAML/JSON already contains node mappings; use the same node validation
 // as converted URI lists without starting a helper process.
 let value;
 try { if(!document.errors.length)value=document.toJS({maxAliasCount:20}); } catch { reject('INVALID_SUBSCRIPTION','配置内容无法解析，请检查后重试'); }
 if(value && typeof value==='object' && !Array.isArray(value)) return canonical(content);
 const result=await new Promise((resolve,rejectPromise)=>{
  const child=execFile(executable,[],{encoding:'utf8',timeout:5000,maxBuffer:MAX_SUBSCRIPTION_BYTES,windowsHide:true},(error,stdout)=>{
   if(error) {rejectPromise(Object.assign(Error('配置内容无法解析，请检查后重试'),{code:'INVALID_SUBSCRIPTION'}));return;}
   resolve(stdout);
  });
  child.stdin.on('error',()=>{});child.stdin.end(content);
 });
 return canonical(result);
}
