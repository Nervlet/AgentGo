import fs from 'node:fs';
import path from 'node:path';

export function nativeHistory(directory, cwd, runId='native-run') {
  const pi=path.join(directory,'pi');fs.mkdirSync(pi,{recursive:true});
  const file=path.join(pi,'fixture.jsonl');let parentId=null,number=0;
  fs.writeFileSync(file,JSON.stringify({type:'session',version:3,id:'native-fixture',cwd:fs.realpathSync(cwd),timestamp:new Date().toISOString()})+'\n');
  function append(type,data){const entry={type,id:'entry-'+(++number),parentId,timestamp:new Date().toISOString(),...data};parentId=entry.id;fs.appendFileSync(file,JSON.stringify(entry)+'\n');return entry.id;}
  append('custom',{customType:'agentgo.run',data:{runId}});
  return {file,append,user:text=>append('message',{message:{role:'user',content:text,timestamp:Date.now()}}),
    assistant:content=>append('message',{message:{role:'assistant',content,stopReason:'stop',timestamp:Date.now()}}),
    result:(id,text)=>append('message',{message:{role:'toolResult',toolCallId:id,toolName:'bash',content:[{type:'text',text}],isError:false,timestamp:Date.now()}})};
}
