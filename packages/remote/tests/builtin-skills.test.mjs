import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import {sessionResources} from '../src/session-resources.mjs';
import {createPiRun,loadPi} from '../src/pi-adapter.mjs';
import {remoteEnvironment} from '../src/environment.mjs';

const name='harmonyos-remote-development';
function fixture(t){
 const home=fs.realpathSync(fs.mkdtempSync(path.join(os.tmpdir(),'agentgo-builtin-skills-')));
 t.after(()=>fs.rmSync(home,{recursive:true,force:true}));
 const cwd=path.join(home,'project');fs.mkdirSync(cwd);
 return {home,cwd,sessionDir:path.join(home,'session'),resourceHome:home};
}
function writeSkill(file,description){
 fs.mkdirSync(path.dirname(file),{recursive:true});
 fs.writeFileSync(file,`---\nname: ${name}\ndescription: ${description}\n---\nFollow the local project workflow.\n`);
}

test('bundled skill is discoverable in empty stable and dev projects without exposing its references as skills',async t=>{
 const f=fixture(t);
 for(const environment of ['stable','dev']){
  const catalog=await sessionResources({...f,resourceHome:remoteEnvironment(environment,f.home).resourceHome});
  assert.deepEqual(catalog.resources.map(item=>[item.kind,item.command]),[['skill','/skill:'+name]]);
  const skill=catalog.resources[0];
  assert.equal(fs.realpathSync(skill.path),fs.realpathSync(new URL(`../skills/${name}/SKILL.md`,import.meta.url)));
 }
});

test('project and machine skills override a bundled name in the catalog used by Pi',async t=>{
 const f=fixture(t),project=path.join(f.cwd,'.pi/skills',name,'SKILL.md'),machine=path.join(f.home,'.pi/agent/skills',name,'SKILL.md');
 writeSkill(project,'Project-specific workflow');writeSkill(machine,'Machine-specific workflow');
 const get=async()=>{
  const {resources}=await sessionResources(f);
  const matches=resources.filter(item=>item.name===name);assert.equal(matches.length,1);return matches[0];
 };
 assert.equal((await get()).path,project);
 fs.unlinkSync(project);assert.equal((await get()).path,machine);
 fs.unlinkSync(machine);assert.notEqual((await get()).path,machine);
});

test('real Pi discovers metadata but only expands the bundled instructions on skill invocation',async t=>{
 const f=fixture(t),{sdk,ai}=await loadPi(),requests=[];
 const load=async()=>({ai,sdk:{...sdk,createAgentSession:async options=>{
  const result=await sdk.createAgentSession(options);
  result.session.agent.streamFunction=(model,context)=>{
   requests.push(structuredClone(context));
   const stream=new ai.AssistantMessageEventStream();
   queueMicrotask(()=>stream.push({type:'done',reason:'stop',message:{role:'assistant',content:[{type:'text',text:'Fixture complete'}],
    api:model.api,provider:model.provider,model:model.id,stopReason:'stop',timestamp:Date.now(),
    usage:{input:1,output:1,cacheRead:0,cacheWrite:0,totalTokens:2,cost:{input:0,output:0,cacheRead:0,cacheWrite:0,total:0}}}}));
   return stream;
  };
  return result;
 }}});
 for(const [index,prompt] of ['Explain the selected project.',`/skill:${name} Build the selected app.`].entries()){
  const run=await createPiRun({...f,sessionDir:path.join(f.home,'run-'+index),prompt,
   model:{provider:'openai',modelId:'gpt-4o-mini'},credential:{apiKey:'synthetic-test-key'}},{load});
  try{await run.prompt();}finally{run.dispose();}
 }
 const skill=fs.readFileSync(new URL(`../skills/${name}/SKILL.md`,import.meta.url),'utf8').split('---\n').slice(2).join('---\n').trim();
 const text=message=>[typeof message.content==='string'?message.content:(message.content??[]).map(block=>block.text??'').join('\n'),...Object.values(message.sections??{})].join('\n');
 const system=requests[0].messages.filter(message=>message.role==='system').map(text).join('\n');
 assert.match(system,/<available_skills>/);
 assert.ok(system.includes(name));
 assert.ok(!system.includes(skill));
 const firstUser=requests[0].messages.find(message=>message.role==='user');
 assert.equal(firstUser.content[0].text,'Explain the selected project.');
 const invoked=requests[1].messages.find(message=>message.role==='user').content[0].text;
 assert.ok(invoked.startsWith(`<skill name="${name}"`));
 assert.ok(invoked.includes(skill));
 assert.ok(invoked.endsWith('Build the selected app.'));
 const references=new URL(`../skills/${name}/references/`,import.meta.url);
 const messages=requests.flatMap(request=>request.messages.map(text)).join('\n');
 for(const file of fs.readdirSync(references).filter(file=>file.endsWith('.md'))){
  const reference=fs.readFileSync(new URL(file,references),'utf8').trim();
  assert.ok(!messages.includes(reference),`${file} must remain available on demand rather than being injected into every invocation`);
 }
});
