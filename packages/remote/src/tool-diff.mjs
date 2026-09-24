import {redact} from './secrets.mjs';
import fs from 'node:fs';
import fsp from 'node:fs/promises';
import {createTwoFilesPatch} from 'diff';
export const DIFF_LIMIT=32*1024;
const FILE_LIMIT=256*1024;
function capture(file){let fd;try{fd=fs.openSync(file,fs.constants.O_RDONLY|fs.constants.O_NONBLOCK);const s=fs.fstatSync(fd);if(!s.isFile()||s.size>FILE_LIMIT)return undefined;const bytes=Buffer.alloc(s.size);let offset=0;while(offset<bytes.length){const n=fs.readSync(fd,bytes,offset,bytes.length-offset,offset);if(!n)return undefined;offset+=n;}if(bytes.includes(0))return undefined;return new TextDecoder('utf-8',{fatal:true}).decode(bytes);}catch(e){return e.code==='ENOENT'?'':undefined;}finally{if(fd!==undefined)fs.closeSync(fd);}}
export function normalizedDiff(value){
 if(!value||typeof value.path!=='string'||typeof value.patch!=='string')return undefined;
 const bytes=Buffer.from(value.patch);let end=Math.min(bytes.length,DIFF_LIMIT);if(end<bytes.length){const line=bytes.lastIndexOf(10,end-1);end=line>=0?line+1:0;}
 return {path:value.path.slice(0,4096),patch:bytes.subarray(0,end).toString('utf8'),added:Number.isInteger(value.added)&&value.added>=0?value.added:0,removed:Number.isInteger(value.removed)&&value.removed>=0?value.removed:0,truncated:!!value.truncated||end<bytes.length};
}
export function patchDiff(file,patch){
 if(typeof patch!=='string')return undefined;
 let added=0,removed=0,inHunk=false;for(let i=0;i<patch.length;){if(patch.startsWith('@@ ',i))inHunk=true;else if(inHunk){if(patch[i]==='+')added++;else if(patch[i]==='-')removed++;}const end=patch.indexOf('\n',i);if(end<0)break;i=end+1;}
 return normalizedDiff({path:file,patch,added,removed,truncated:false});
}
export function fileDiff(file,before,after,secret){
 if(before===undefined||after===undefined)return {path:file,patch:'',added:0,removed:0,truncated:true};
 file=redact(file,secret);before=redact(before,secret);after=redact(after,secret);
 try{const patch=createTwoFilesPatch(file,file,before,after,undefined,undefined,{context:3,timeout:80,maxEditLength:20000});
 return patch===undefined?{path:file,patch:'',added:0,removed:0,truncated:true}:patchDiff(file,patch);}
 catch{return {path:file,patch:'',added:0,removed:0,truncated:true};}
}
// The operations callback runs inside Pi's file mutation lock, so successive writes
// to the same path each retain their own before/after contents.
export function writeToolWithDiff(sdk,cwd,secret){
 const definition=sdk.createWriteToolDefinition(cwd);
 return {...definition,async execute(id,args,signal,onUpdate,ctx){let diff;
  const tool=sdk.createWriteToolDefinition(cwd,{operations:{mkdir:dir=>fsp.mkdir(dir,{recursive:true}),writeFile:async(file,content)=>{const before=capture(file);await fsp.writeFile(file,content,'utf8');diff=fileDiff(file,before,capture(file),secret);}}});
  const result=await tool.execute(id,args,signal,onUpdate,ctx);return {...result,details:{...result.details,agentgoDiff:diff}};
 }};
}

// Capture the SDK-resolved path (including ~ and @ normalization) instead of
// guessing it from the model's original argument. Keep Pi's edit implementation.
export function editToolWithDiff(sdk,cwd,secret){
 const definition=sdk.createEditToolDefinition(cwd);
 return {...definition,async execute(id,args,signal,onUpdate,ctx){let file='';
  const tool=sdk.createEditToolDefinition(cwd,{operations:{access:p=>fsp.access(p,fs.constants.R_OK|fs.constants.W_OK),readFile:p=>fsp.readFile(p),writeFile:async(p,content)=>{file=p;await fsp.writeFile(p,content,'utf8');}}});
  const result=await tool.execute(id,args,signal,onUpdate,ctx);
  const diff=patchDiff(redact(file,secret),redact(result.details?.patch,secret));
  return {...result,details:{...result.details,agentgoDiff:diff}};
 }};
}
