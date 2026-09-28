import fs from 'node:fs';
import path from 'node:path';
import os from 'node:os';
import {fileURLToPath} from 'node:url';
import {createHash} from 'node:crypto';
import {privateDirectory} from './paths.mjs';
const MAX_FILES=256,MAX_BYTES=128*1024,MAX_TOTAL=2*1024*1024;
const BUILTIN_SKILLS=fileURLToPath(new URL('../skills/',import.meta.url));
// Discover Markdown only. Neither project settings, extensions nor package manifests are executed.
export function resourcePaths(cwd,home=os.homedir()){
 let count=0,total=0,visited=0;const skills=[],prompts=[];const seen=new Set();
 function add(file,output){try{const real=fs.realpathSync(file);if(seen.has(real))return;const st=fs.statSync(real);if(!st.isFile()||!st.size||st.size>MAX_BYTES||count>=MAX_FILES||total+st.size>MAX_TOTAL)return;seen.add(real);count++;total+=st.size;output.push(real);}catch{}}
 function walk(dir,output,depth=0){if(depth>8||count>=MAX_FILES||visited++>=1024)return;let entries;try{entries=fs.readdirSync(dir,{withFileTypes:true}).sort((a,b)=>a.name.localeCompare(b.name));}catch{return;}for(const entry of entries.slice(0,2048)){if(count>=MAX_FILES)return;const file=path.join(dir,entry.name);if(entry.isDirectory()&&output===skills)walk(file,output,depth+1);else if((entry.isFile()||entry.isSymbolicLink())&&entry.name.endsWith('.md')&&(output===prompts||entry.name==='SKILL.md'||depth===0))add(file,output);}}
 // Project, then machine, then bundled skills win name collisions in the Pi loader.
 for(const base of [path.join(cwd,'.pi'),path.join(home,'.pi','agent')]){walk(path.join(base,'skills'),skills);walk(path.join(base,'prompts'),prompts);}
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
