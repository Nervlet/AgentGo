import fs from 'node:fs';
import path from 'node:path';
import {fileURLToPath} from 'node:url';
export const PI_VERSION='0.87.0';
export function dependencyVersion(name){
 let directory=path.dirname(fileURLToPath(import.meta.resolve(name)));
 while(directory!==path.dirname(directory)){
  const file=path.join(directory,'package.json');
  if(fs.existsSync(file)){const metadata=JSON.parse(fs.readFileSync(file,'utf8'));if(metadata.name===name)return metadata.version;}
  directory=path.dirname(directory);
 }
 throw Error('Package metadata is missing');
}
export function sdkAvailable(){try{return ['@earendil-works/pi-coding-agent','@earendil-works/pi-ai'].every(name=>dependencyVersion(name)===PI_VERSION);}catch{return false;}}
