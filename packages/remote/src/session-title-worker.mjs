import {loadPi} from './pi-adapter.mjs';
import {prepareProviderRuntime,installProviderFetchGuard,radiusGateway} from './provider-runtime.mjs';
import {installProxyTransport} from '../../../plugins/packages/network-proxy/src/transport.mjs';
import {generateSessionTitle} from '../../../plugins/packages/session-naming/src/core.mjs';
import {generatePromptSuggestion} from '../../../plugins/packages/session-naming/src/prompt-suggestion.mjs';
import {normalizeModel,normalizeCredential} from './model.mjs';
import {redact} from './secrets.mjs';
import {sideChatModelContext,sideChatAnswer} from './side-chat-context.mjs';
let started=false;
process.umask(0o077);
process.on('disconnect',()=>process.exit(0));
process.on('message',async config=>{
  if(started||config?.type!=='generate')return;started=true;
  const releaseProxy=installProxyTransport();let releaseGuard=()=>{};
  const suggestion=config.purpose==='suggestion', side=config.purpose==='side';
  const generate=suggestion?generatePromptSuggestion:generateSessionTitle;
  let value=null;
  try {
    const selection=normalizeModel(config.model),credential=normalizeCredential(selection,config.credential);
    releaseGuard=installProviderFetchGuard(selection.provider==='radius'?radiusGateway(selection):undefined);
    const {sdk,ai}=await loadPi();
    const {modelRuntime,model,thinkingLevel}=await prepareProviderRuntime({...selection,thinkingLevel:undefined},credential.apiKey,sdk,ai,credential);
    if(side){
      const context=sideChatModelContext(config.request.question,config.request.previous,config.context);
      const response=await modelRuntime.streamSimple(model,context,{maxTokens:1800,reasoning:thinkingLevel}).result();
      const answer=sideChatAnswer(response);
      value=answer?redact(answer,credential.apiKey):null;
    }else value=await generate(config.messages,{
      currentTitle:config.currentTitle,
      complete:async(prompt,signal)=>{
        const result=await modelRuntime.streamSimple(model,{messages:[{role:'user',content:[{type:'text',text:prompt}],timestamp:Date.now()}]},
          {signal,maxTokens: suggestion?256:1024,reasoning:thinkingLevel}).result();
        if(result.stopReason==='error'||result.stopReason==='aborted')return '';
        return redact(result.content.filter(b=>b.type==='text').map(b=>b.text).join(''),credential.apiKey);
      }
    });
  }catch{}finally{releaseGuard();releaseProxy();if(config.credential)config.credential.apiKey='';}
  if(process.connected)process.send(side?{sideAnswer:value}:suggestion?{suggestion:value}:{title:value},()=>process.exit(0));else process.exit(0);
});
