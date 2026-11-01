import fs from 'node:fs/promises';
import path from 'node:path';
import {fileURLToPath} from 'node:url';
import {createHash} from 'node:crypto';
import {gunzipSync} from 'node:zlib';

const root=path.resolve(path.dirname(fileURLToPath(import.meta.url)),'..');
export const MIHOMO_VERSION='v1.19.31';
export const MIHOMO_ARTIFACTS=Object.freeze({
 'darwin-arm64':{file:'mihomo-darwin-arm64-v1.19.31.gz',sha256:'d131f44b3deb2a8356f7ac75048ad67a10d53243323951c4f3cda7b672922963'},
 'linux-arm64':{file:'mihomo-linux-arm64-v1.19.31.gz',sha256:'9e0f11afbf38426b8bd88fdc594678f8161c57eccb4e1b77acb12b493904f1d4'},
 'linux-x64':{file:'mihomo-linux-amd64-compatible-v1.19.31.gz',sha256:'04cf9f09671704f839ddbee2e93069dc831a4123a75281e725d1d96ab9ac1afc'}
});
export async function prepareMihomoRuntime(platform,{offline=false,cache=path.join(root,'.native-deps/mihomo-remote')}={}) {
 const artifact=MIHOMO_ARTIFACTS[platform];if(!artifact)throw Error('Unsupported Mihomo target: '+platform);
 await fs.mkdir(cache,{recursive:true});
 const archive=path.join(cache,artifact.file);let compressed;
 try{compressed=await fs.readFile(archive);}catch(error){
  if(error.code!=='ENOENT'||offline)throw Error('Missing verified Mihomo archive for '+platform);
  const response=await fetch('https://github.com/MetaCubeX/mihomo/releases/download/'+MIHOMO_VERSION+'/'+artifact.file,{signal:AbortSignal.timeout(120000)});
  if(!response.ok)throw Error('Mihomo download returned HTTP '+response.status);
  compressed=Buffer.from(await response.arrayBuffer());
 }
 if(compressed.length>40*1024*1024||createHash('sha256').update(compressed).digest('hex')!==artifact.sha256)throw Error('Mihomo archive checksum mismatch: '+platform);
 await fs.writeFile(archive,compressed,{mode:0o600});
 const executable=path.join(cache,'mihomo-'+platform);
 const bytes=gunzipSync(compressed,{maxOutputLength:120*1024*1024});
 if(platform.startsWith('linux-')&&(bytes.length<20||bytes.readUInt32BE(0)!==0x7f454c46||bytes[4]!==2||bytes[5]!==1||bytes.readUInt16LE(18)!==(platform==='linux-arm64'?183:62)))throw Error('Invalid Linux Mihomo architecture');
 if(platform==='darwin-arm64'&&(bytes.readUInt32LE(0)!==0xfeedfacf||bytes.readUInt32LE(4)!==0x0100000c))throw Error('Invalid macOS Mihomo architecture');
 await fs.writeFile(executable,bytes,{mode:0o700});await fs.chmod(executable,0o700);
 return {executable,version:MIHOMO_VERSION,archiveSha256:artifact.sha256,sha256:createHash('sha256').update(bytes).digest('hex')};
}
if(process.argv[1]&&path.resolve(process.argv[1])===fileURLToPath(import.meta.url)) {
 for(const target of Object.keys(MIHOMO_ARTIFACTS))console.log(target,await prepareMihomoRuntime(target,{offline:process.argv.includes('--offline')}));
}
