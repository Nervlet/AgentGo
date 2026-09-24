export function codexCredential(overrides={}) {
 const accountId=overrides.accountId??'account-fixture',expiresAt=overrides.expiresAt??Date.now()+3600000;
 const header=overrides.header??{alg:'RS256',typ:'JWT'};
 const payload=overrides.payload??{exp:Math.floor(expiresAt/1000),'https://api.openai.com/auth':{chatgpt_account_id:accountId}};
 return {apiKey:[header,payload].map(value=>Buffer.from(JSON.stringify(value)).toString('base64url')).join('.')+'.synthetic-signature',authType:'oauth',accountId,expiresAt,...Object.fromEntries(Object.entries(overrides).filter(([key])=>!['header','payload'].includes(key)))};
}
export function codexSse(text='Codex fixture answer') {
 const message={id:'msg_fixture',type:'message',role:'assistant',status:'completed',content:[{type:'output_text',text,annotations:[]}]};
 const events=[{type:'response.created',response:{id:'resp_fixture',status:'in_progress',output:[]}},
 {type:'response.output_item.added',output_index:0,item:{...message,status:'in_progress',content:[]}},
 {type:'response.content_part.added',item_id:message.id,output_index:0,content_index:0,part:{type:'output_text',text:'',annotations:[]}},
 {type:'response.output_text.delta',item_id:message.id,output_index:0,content_index:0,delta:text},
 {type:'response.output_text.done',item_id:message.id,output_index:0,content_index:0,text},
 {type:'response.output_item.done',output_index:0,item:message},
 {type:'response.completed',response:{id:'resp_fixture',status:'completed',output:[message],usage:{input_tokens:4,output_tokens:3,total_tokens:7,input_tokens_details:{cached_tokens:0}}}}];
 return new Response(events.map(event=>'event: '+event.type+'\ndata: '+JSON.stringify(event)+'\n\n').join(''),{headers:{'content-type':'text/event-stream'}});
}
