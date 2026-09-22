import {generateSessionTitle} from './core.mjs';
/** Standalone Pi adapter; AgentGo uses the same core with its native credential/transport adapters. */
export default function sessionNaming(pi) {
  let epoch=0, locked=false, ownName, controller;
  const cancel=()=>{epoch++;controller?.abort();controller=undefined;};
  pi.on('session_start',()=>{cancel();ownName=undefined;locked=!!pi.getSessionName();});
  pi.on('session_shutdown',cancel);
  pi.on('session_info_changed',event=>{if(event.name!==ownName){locked=true;cancel();}});
  pi.on('agent_start',cancel);
  pi.on('agent_settled',(_event,ctx)=>{
    if(locked||ownName||controller||!ctx.model)return;
    const revision=epoch;controller=new AbortController();const running=controller;
    void generateSessionTitle(ctx.sessionManager.getBranch().filter(e=>e.type==='message').map(e=>e.message),{
      signal:running.signal,
      complete:async(prompt,signal)=>{
        const {completeSimple}=await import('@earendil-works/pi-ai/compat');
        const {clampThinkingLevel}=await import('@earendil-works/pi-ai');
        const auth=await ctx.modelRegistry.getApiKeyAndHeaders(ctx.model);
        if(!auth?.ok||!auth.apiKey)return '';
        const response=await completeSimple(ctx.model,{messages:[{role:'user',content:[{type:'text',text:prompt}],timestamp:Date.now()}]},
          {apiKey:auth.apiKey,headers:auth.headers,signal,maxTokens: 1024,reasoning:clampThinkingLevel(ctx.model,'off')});
        if(response.stopReason==='error'||response.stopReason==='aborted')return '';
        return response.content.filter(b=>b.type==='text').map(b=>b.text).join('');
      }
    }).then(title=>{if(title&&!locked&&epoch===revision){ownName=title;pi.setSessionName(title);}})
      .catch(()=>{}).finally(()=>{if(controller===running)controller=undefined;});
  });
}
