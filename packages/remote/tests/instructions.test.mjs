import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import {agentInstructions} from '../src/instructions.mjs';
function fixture(t){const home=fs.mkdtempSync(path.join(os.tmpdir(),'agentgo-context-'));t.after(()=>fs.rmSync(home,{recursive:true,force:true}));const cwd=path.join(home,'project'),machine=path.join(home,'.pi/agent');fs.mkdirSync(cwd);fs.mkdirSync(machine,{recursive:true});return{home,cwd,machine};}
test('machine and project guidance are both loaded in order and refreshed for every run',t=>{
 const f=fixture(t),machine=path.join(f.machine,'AGENTS.md'),project=path.join(f.cwd,'AGENTS.md');
 fs.writeFileSync(project,'project rules');assert.deepEqual(agentInstructions(f.cwd,f.home),[{path:project,content:'project rules'}]);
 fs.writeFileSync(machine,'machine rules');assert.deepEqual(agentInstructions(f.cwd,f.home),[{path:machine,content:'machine rules'},{path:project,content:'project rules'}]);
 fs.writeFileSync(machine,'updated');assert.equal(agentInstructions(f.cwd,f.home)[0].content,'updated');assert.equal(fs.readFileSync(project,'utf8'),'project rules');
 assert.equal(agentInstructions(f.machine,f.home).length,1);
});
test('invalid or oversized machine guidance leaves valid project guidance available',t=>{
 const f=fixture(t),machine=path.join(f.machine,'AGENTS.md'),project=path.join(f.cwd,'AGENTS.md');fs.writeFileSync(project,'project');
 for(const content of [Buffer.from([255]),Buffer.alloc(128*1024+1,'x'),Buffer.from('null\0')]){fs.writeFileSync(machine,content);assert.deepEqual(agentInstructions(f.cwd,f.home).map(v=>v.path),[project]);}
 fs.unlinkSync(machine);fs.symlinkSync(project,machine);assert.deepEqual(agentInstructions(f.cwd,f.home).map(v=>v.path),[project]);
});

import {remoteEnvironment} from '../src/environment.mjs';
import {resourcePaths} from '../src/session-resources.mjs';
test('environment scopes isolate machine instructions and resources while retaining project files',t=>{
 const f=fixture(t),stable=remoteEnvironment('stable',f.home),dev=remoteEnvironment('dev',f.home);
 for(const [scope,content] of [[stable,'stable'],[dev,'dev']]){
  const dir=path.join(scope.resourceHome,'.pi/agent');fs.mkdirSync(path.join(dir,'prompts'),{recursive:true});
  fs.writeFileSync(path.join(dir,'AGENTS.md'),content);fs.writeFileSync(path.join(dir,'prompts','hello.md'),content);
 }
 fs.writeFileSync(path.join(f.cwd,'AGENTS.md'),'project');
 assert.deepEqual(agentInstructions(f.cwd,dev.resourceHome).map(v=>v.content),['dev','project']);
 assert.deepEqual(agentInstructions(f.cwd,stable.resourceHome).map(v=>v.content),['stable','project']);
 assert.ok(resourcePaths(f.cwd,dev.resourceHome).prompts.every(p=>p.startsWith(fs.realpathSync(dev.root))));
 assert.ok(resourcePaths(f.cwd,stable.resourceHome).prompts.every(p=>!p.startsWith(fs.realpathSync(dev.root))));
 assert.notEqual(stable.dataDir,dev.dataDir);assert.throws(()=>remoteEnvironment('unknown',f.home));
});
