import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import {resourcePaths,sessionResources} from '../src/session-resources.mjs';
import {remoteEnvironment} from '../src/environment.mjs';

function fixture(t){
 const root=fs.realpathSync(fs.mkdtempSync(path.join(os.tmpdir(),'agentgo-skill-discovery-')));
 t.after(()=>fs.rmSync(root,{recursive:true,force:true}));
 const home=path.join(root,'home'),repo=path.join(home,'repo'),cwd=path.join(repo,'apps','client');
 fs.mkdirSync(cwd,{recursive:true});fs.mkdirSync(path.join(repo,'.git'));
 return {root,home,repo,cwd,resourceHome:home,sessionDir:path.join(root,'session')};
}
function write(file,text){fs.mkdirSync(path.dirname(file),{recursive:true});fs.writeFileSync(file,text);return file;}
function skill(directory,name,description=name){
 return write(path.join(directory,'SKILL.md'),`---\nname: ${name}\ndescription: ${description}\n---\nFollow this fixture workflow.\n`);
}
const names=catalog=>catalog.resources.filter(item=>item.kind==='skill').map(item=>item.name);

test('App catalog discovers cwd .pi, ancestor .agents and machine skills, but stops at the repository root',async t=>{
 const f=fixture(t);
 const local=skill(path.join(f.cwd,'.pi/skills/local'),'local');
 const near=skill(path.join(f.cwd,'.agents/skills/near'),'near');
 const parent=skill(path.join(f.repo,'apps/.agents/skills/parent'),'parent');
 const repo=skill(path.join(f.repo,'.agents/skills/repo'),'repo');
 const personalPi=skill(path.join(f.home,'.pi/agent/skills/personal-pi'),'personal-pi');
 const personalAgents=skill(path.join(f.home,'.agents/skills/personal-agents'),'personal-agents');
 skill(path.join(f.root,'.agents/skills/outside'),'outside');
 skill(path.join(f.repo,'.pi/skills/not-cwd'),'not-cwd');
 const catalog=await sessionResources(f);
 assert.deepEqual(names(catalog),['local','near','parent','repo','personal-pi','personal-agents','harmonyos-remote-development']);
 assert.deepEqual(catalog.resources.slice(0,6).map(item=>item.path),[local,near,parent,repo,personalPi,personalAgents]);
 assert.equal(catalog.resources.find(item=>item.name==='repo').command,'/skill:repo');
 assert.ok(catalog.resources.find(item=>item.name==='repo').description);
});

test('refreshing the catalog sees added, edited and removed workspace skills without a loader cache',async t=>{
 const f=fixture(t);assert.ok(!names(await sessionResources(f)).includes('fresh'));
 const file=skill(path.join(f.repo,'.agents/skills/fresh'),'fresh','Initial workflow');
 assert.equal((await sessionResources(f)).resources.find(item=>item.name==='fresh').description,'Initial workflow');
 skill(path.dirname(file),'fresh','Updated workflow');
 assert.equal((await sessionResources(f)).resources.find(item=>item.name==='fresh').description,'Updated workflow');
 fs.unlinkSync(file);assert.ok(!names(await sessionResources(f)).includes('fresh'));
});

test('a Worktree .git file is an ancestor boundary, even when its gitdir is elsewhere',async t=>{
 const f=fixture(t);fs.rmSync(path.join(f.repo,'.git'),{recursive:true});
 write(path.join(f.repo,'.git'),'gitdir: ../main/.git/worktrees/test\n');
 skill(path.join(f.repo,'.agents/skills/worktree'),'worktree');
 skill(path.join(f.root,'.agents/skills/outside'),'outside');
 assert.deepEqual(names(await sessionResources(f)),['worktree','harmonyos-remote-development']);
});

test('non-Git directories discover ancestor Agent Skills without promoting personal skills above machine .pi',async t=>{
 const f=fixture(t);fs.rmSync(path.join(f.repo,'.git'),{recursive:true});
 const parent=skill(path.join(f.repo,'.agents/skills/parent'),'parent');
 const personalPi=skill(path.join(f.home,'.pi/agent/skills/pi'),'collision','Machine Pi winner');
 skill(path.join(f.home,'.agents/skills/agents'),'collision','Machine Agents loser');
 const catalog=await sessionResources(f);
 assert.deepEqual(names(catalog),['parent','collision','harmonyos-remote-development']);
 assert.equal(catalog.resources.find(item=>item.name==='collision').path,personalPi);
 assert.equal(catalog.resources.find(item=>item.name==='parent').path,parent);
});

test('duplicate names resolve in cwd .pi, nearest project .agents, machine and bundled order',async t=>{
 const f=fixture(t),name='harmonyos-remote-development';
 const files=[
  skill(path.join(f.cwd,'.pi/skills/pi'),name,'Local Pi'),
  skill(path.join(f.cwd,'.agents/skills/near'),name,'Local Agents'),
  skill(path.join(f.repo,'.agents/skills/root'),name,'Repository Agents'),
  skill(path.join(f.home,'.pi/agent/skills/pi'),name,'Personal Pi'),
  skill(path.join(f.home,'.agents/skills/agents'),name,'Personal Agents')
 ];
 for(const expected of files){
  const matches=(await sessionResources(f)).resources.filter(item=>item.name===name);
  assert.equal(matches.length,1);assert.equal(matches[0].path,expected);fs.unlinkSync(expected);
 }
 assert.equal((await sessionResources(f)).resources.find(item=>item.name===name).path.includes('/packages/remote/skills/'),true);
});

test('Dev and stable personal .agents directories stay isolated, including a non-Git cwd beneath HOME',t=>{
 const f=fixture(t);fs.rmSync(path.join(f.repo,'.git'),{recursive:true});
 const stable=remoteEnvironment('stable',f.home),dev=remoteEnvironment('dev',f.home);
 const stableFile=skill(path.join(f.home,'.agents/skills/personal'),'stable-personal');
 const devFile=skill(path.join(dev.resourceHome,'.agents/skills/personal'),'dev-personal');
 const project=skill(path.join(f.repo,'.agents/skills/project'),'project');
 const stablePaths=resourcePaths(f.cwd,stable.resourceHome,f.home).skills;
 const devPaths=resourcePaths(f.cwd,dev.resourceHome,f.home).skills;
 assert.ok(stablePaths.includes(stableFile));assert.ok(!stablePaths.includes(devFile));
 assert.ok(devPaths.includes(devFile));assert.ok(!devPaths.includes(stableFile));
 assert.ok(stablePaths.includes(project));assert.ok(devPaths.includes(project));
});

test('linked skill directories and files deduplicate by canonical path; references and cycles are not extra skills',async t=>{
 const f=fixture(t),external=path.join(f.root,'shared');
 const file=skill(external,'linked');
 skill(path.join(external,'references/another'),'must-not-list');
 const agents=path.join(f.repo,'.agents/skills');fs.mkdirSync(agents,{recursive:true});
 fs.symlinkSync(external,path.join(agents,'linked'));fs.symlinkSync(external,path.join(agents,'alias'));
 fs.symlinkSync(agents,path.join(agents,'cycle'));fs.symlinkSync('/nonexistent/agentgo-skill',path.join(agents,'broken'));
 fs.mkdirSync(path.join(f.cwd,'.pi/skills'),{recursive:true});fs.symlinkSync(file,path.join(f.cwd,'.pi/skills/linked.md'));
 const catalog=await sessionResources(f);
 assert.deepEqual(names(catalog),['linked','harmonyos-remote-development']);
 assert.equal(catalog.resources.find(item=>item.name==='linked').path,file);
});

test('portable Agent Skills do not turn root Markdown or hidden dependencies into skills',async t=>{
 const f=fixture(t),agents=path.join(f.repo,'.agents/skills');
 write(path.join(agents,'README.md'),'---\nname: root-markdown\ndescription: Not a skill directory\n---\nReference only.');
 skill(path.join(agents,'.hidden'),'hidden');skill(path.join(agents,'node_modules/dependency'),'dependency');
 write(path.join(f.cwd,'.pi/skills/standalone.md'),'---\nname: standalone\ndescription: Pi standalone skill\n---\nUse this skill.');
 assert.deepEqual(names(await sessionResources(f)),['standalone','harmonyos-remote-development']);
});

test('resource byte and file limits still apply to .agents and prompt discovery remains .pi-only',t=>{
 const f=fixture(t);
 const oversized=skill(path.join(f.repo,'.agents/skills/oversized'),'oversized');fs.appendFileSync(oversized,'x'.repeat(128*1024));
 write(path.join(f.cwd,'.pi/prompts/review.md'),'Review the change.');
 write(path.join(f.repo,'.agents/prompts/not-a-prompt.md'),'Do not load this.');
 let found=resourcePaths(f.cwd,f.home);
 assert.ok(!found.skills.includes(oversized));assert.equal(found.prompts.length,1);
 for(let i=0;i<260;i++)skill(path.join(f.cwd,'.agents/skills/skill-'+String(i).padStart(3,'0')),'skill-'+i);
 found=resourcePaths(f.cwd,f.home);assert.equal(found.skills.length,256);assert.equal(found.prompts.length,0);
});
