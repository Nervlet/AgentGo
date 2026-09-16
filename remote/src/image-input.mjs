import fs from 'node:fs';
import path from 'node:path';
import {fail} from './errors.mjs';
export const IMAGE_COUNT_LIMIT=10, IMAGE_SIZE_LIMIT=20*1024*1024, IMAGE_TOTAL_LIMIT=32*1024*1024;
const types=new Set(['image/png','image/jpeg','image/webp','image/gif']);
export function imageReferences(value){
 if(value===undefined)return [];
 if(!Array.isArray(value)||value.length>IMAGE_COUNT_LIMIT)fail('INVALID_IMAGES','最多添加 10 张图片');
 return value.map(item=>{if(!item||typeof item.path!=='string'||!path.isAbsolute(item.path)||item.path.length>4096||/[\x00-\x1f\x7f]/.test(item.path)||!types.has(item.mimeType))fail('INVALID_IMAGES','图片路径或格式无效，仅支持 PNG、JPEG、WebP 和 GIF');return {path:path.normalize(item.path),mimeType:item.mimeType};});
}
function actualMime(bytes){
 if(bytes.subarray(0,8).equals(Buffer.from([137,80,78,71,13,10,26,10])))return 'image/png';
 if(bytes[0]===255&&bytes[1]===216&&bytes[2]===255)return 'image/jpeg';
 if(['GIF87a','GIF89a'].includes(bytes.subarray(0,6).toString('ascii')))return 'image/gif';
 if(bytes.subarray(0,4).toString('ascii')==='RIFF'&&bytes.subarray(8,12).toString('ascii')==='WEBP')return 'image/webp';
}
// Open a descriptor before checking size/type: FIFOs and changing paths must not block the worker.
export function readImageInputs(value,{metadataOnly=false}={}){
 const refs=imageReferences(value);let total=0;
 return refs.map(item=>{let fd;try{
  fd=fs.openSync(item.path,fs.constants.O_RDONLY|fs.constants.O_NONBLOCK);const stat=fs.fstatSync(fd);
  if(!stat.isFile()||stat.size<=0||stat.size>IMAGE_SIZE_LIMIT)fail('INVALID_IMAGES','图片必须是普通文件，且每张不超过 20 MiB');
  total+=stat.size;if(total>IMAGE_TOTAL_LIMIT)fail('INVALID_IMAGES','图片总大小不能超过 32 MiB');
  const header=Buffer.alloc(12);fs.readSync(fd,header,0,12,0);if(actualMime(header)!==item.mimeType)fail('INVALID_IMAGES','图片内容与声明格式不一致，请重新添加');
  if(metadataOnly)return item;
  const bytes=Buffer.alloc(stat.size);let offset=0;while(offset<bytes.length){const count=fs.readSync(fd,bytes,offset,bytes.length-offset,offset);if(!count)fail('INVALID_IMAGES','图片读取不完整，请重新上传');offset+=count;}
  const after=fs.fstatSync(fd);if(after.size!==stat.size||after.mtimeMs!==stat.mtimeMs||after.ctimeMs!==stat.ctimeMs)fail('INVALID_IMAGES','图片在读取时发生变化，请重新上传');
  return {type:'image',mimeType:item.mimeType,data:bytes.toString('base64')};
 }catch(error){if(error.code==='INVALID_IMAGES')throw error;fail('INVALID_IMAGES','无法读取图片，请重新上传后发送');}finally{if(fd!==undefined)fs.closeSync(fd);}});
}
export function modelImages(model,value){const refs=imageReferences(value);if(refs.length&&!model.input?.includes('image'))fail('IMAGE_MODEL_UNSUPPORTED','当前模型不支持图片识别，请切换支持视觉的模型');return readImageInputs(refs);}
