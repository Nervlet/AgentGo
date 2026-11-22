import fs from 'node:fs';
import path from 'node:path';
import os from 'node:os';
import {fileURLToPath} from 'node:url';
import {createHash} from 'node:crypto';
import {privateDirectory} from './paths.mjs';
const MAX_FILES=256,MAX_BYTES=128*1024,MAX_TOTAL=2*1024*1024;
const BUILTIN_SKILLS=fileURLToPath(new URL('../skills/',import.meta.url));
// Discover Markdown only. Neither project settings, extensions nor package manifests are executed.
export function resourcePaths(cwd,home=os.homedir(),userHome=os.homedir()){
 let count=0;
 let total=0;
 const skills=[];
 const prompts=[];
 const seen=new Set();
 const directories=new Set();
 const canonical=file=>{try{return fs.realpathSync(file);}catch{return path.resolve(file);}};
 function add(file,output){try{const real=fs.realpathSync(file);if(seen.has(real))return;const st=fs.statSync(real);if(!st.isFile()||!st.size||st.size>MAX_BYTES||count>=MAX_FILES||total+st.size>MAX_TOTAL)return;seen.add(real);count++;total+=st.size;output.push(real);}catch{}}
 function walk(dir,output,mode='pi',depth=0){
  if(depth>8||count>=MAX_FILES||directories.size>=1024)return;
  let entries;
  try{
   const real=fs.realpathSync(dir);if(directories.has(real))return;
   directories.add(real);entries=fs.readdirSync(real,{withFileTypes:true}).sort((a,b)=>a.name.localeCompare(b.name)).slice(0,2048);
  }catch{return;}
  // A skill directory owns its references; they are not separate skills.
  if(output===skills&&entries.some(entry=>entry.name==='SKILL.md')){
   const manifest=path.join(dir,'SKILL.md');
   try{if(fs.statSync(manifest).isFile()){add(manifest,output);return;}}catch{}
  }
  for(const entry of entries){
   if(count>=MAX_FILES)return;
   if(entry.name.startsWith('.')||entry.name==='node_modules')continue;
   const file=path.join(dir,entry.name);
   let stat=entry;
   if(entry.isSymbolicLink()){try{stat=fs.statSync(file);}catch{continue;}}
   if(stat.isDirectory()&&output===skills)walk(file,output,mode,depth+1);
   else if(stat.isFile()&&entry.name.endsWith('.md')&&(output===prompts||(mode==='pi'?depth===0:depth>0)))add(file,output);
  }
 }
 // Match Pi's directory order without enabling settings, packages or extensions.
 // .pi is cwd-local; .agents is searched upwards, stopping at a .git directory or Worktree file.
 const project=canonical(cwd);
 const machineAgents=canonical(path.join(home,'.agents','skills'));
 const personalAgents=new Set([machineAgents,canonical(path.join(userHome,'.agents','skills'))]);
 walk(path.join(project,'.pi','skills'),skills);
 for(let dir=project;;dir=path.dirname(dir)){
  const agents=path.join(dir,'.agents','skills');
  if(!personalAgents.has(canonical(agents)))walk(agents,skills,'agents');
  if(fs.existsSync(path.join(dir,'.git'))||path.dirname(dir)===dir)break;
 }
 walk(path.join(project,'.pi','prompts'),prompts);
 walk(path.join(home,'.pi','agent','skills'),skills);
 walk(machineAgents,skills,'agents');
 walk(path.join(home,'.pi','agent','prompts'),prompts);
 walk(BUILTIN_SKILLS,skills);
 return {skills,prompts};
}
export async function createResourceLoader(config,sdk,settingsManager,extra={}){
 const agentDir=privateDirectory(path.join(config.sessionDir,'runtime'));const loaderDir=privateDirectory(path.join(agentDir,'empty-project'));const paths=resourcePaths(config.cwd,config.resourceHome);
 const loader=new sdk.DefaultResourceLoader({cwd:loaderDir,agentDir,settingsManager,noExtensions:true,noSkills:true,noPromptTemplates:true,noThemes:true,noContextFiles:true,additionalSkillPaths:paths.skills,additionalPromptTemplatePaths:paths.prompts,...extra});
 await loader.reload();return loader;
}
export function listedResources(loader){
 const item=(kind,x)=>({id:createHash('sha256').update(kind+'\0'+x.filePath).digest('hex').slice(0,24),kind,name:String(x.name).slice(0,200),description:String(x.description??'').slice(0,1000),path:x.filePath,command:kind==='skill'?'/skill:'+x.name:'/'+x.name});
 return [...loader.getSkills().skills.map(x=>item('skill',x)),...loader.getPrompts().prompts.map(x=>item('prompt',x))].filter(x=>!/[\s<>]/.test(x.name)).slice(0,MAX_FILES);
}
export async function sessionResources(config,{load}={}){
 const {sdk}=await (load??(await import('./pi-adapter.mjs')).loadPi)();
 const settings=sdk.SettingsManager.inMemory({defaultProjectTrust:'never',enableInstallTelemetry:false,packages:[],extensions:[],skills:[],prompts:[],themes:[]});
 const loader=await createResourceLoader(config,sdk,settings);return {resources:listedResources(loader)};
}
