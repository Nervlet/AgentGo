import fs from 'node:fs';
import path from 'node:path';
import {createHash} from 'node:crypto';
import {spawnSync} from 'node:child_process';
import {fileURLToPath} from 'node:url';
const root=path.resolve(path.dirname(fileURLToPath(import.meta.url)),'..');
const lockPath=path.join(root,'scripts/mihomo-native-lock.json');
const lock=JSON.parse(fs.readFileSync(lockPath,'utf8'));
const directory=path.join(root,'plugins/packages/network-proxy/native');
const cache=path.join(root,'.native-deps/mihomo');
const source=path.join(cache,lock.core.directory);
const sha=bytes=>createHash('sha256').update(bytes).digest('hex');
export function subscriptionInputsHash() {
 return sha(Buffer.concat([fs.readFileSync(lockPath),fs.readFileSync(fileURLToPath(import.meta.url)),...['subscription.go','subscription_test.go','cli.go'].map(name=>fs.readFileSync(path.join(directory,name)))]));
}
function command(binary,args,cwd,env=process.env) {
 const r=spawnSync(binary,args,{cwd,env,stdio:'inherit'});
 if(r.error||r.status!==0)throw Error('Subscription parser build failed');
}
export async function prepareSubscriptionSource({offline=false}={}) {
 fs.mkdirSync(cache,{recursive:true});
 const archive=path.join(cache,'mihomo-source.tar.gz');
 if(!fs.existsSync(archive)) {
  if(offline)throw Error('Missing verified Mihomo source archive');
  const r=await fetch(lock.core.url,{signal:AbortSignal.timeout(120000)});
  if(!r.ok)throw Error('Cannot download Mihomo source: HTTP '+r.status);
  const data=Buffer.from(await r.arrayBuffer());if(sha(data)!==lock.core.sha256)throw Error('Mihomo source checksum mismatch');fs.writeFileSync(archive,data);
 }
 if(sha(fs.readFileSync(archive))!==lock.core.sha256)throw Error('Mihomo source checksum mismatch');
 if(!fs.existsSync(source))command('/usr/bin/tar',['-xzf',archive,'-C',cache],cache);
 const shared=path.join(source,'component/agentgosubscription'),cli=path.join(source,'cmd/agentgo-subscription');
 fs.mkdirSync(shared,{recursive:true});fs.mkdirSync(cli,{recursive:true});
 for(const name of ['subscription.go','subscription_test.go'])fs.copyFileSync(path.join(directory,name),path.join(shared,name));
 fs.copyFileSync(path.join(directory,'cli.go'),path.join(cli,'main.go'));
 return source;
}
export async function prepareSubscriptionParser(platform,{offline=false}={}) {
 const target={'darwin-arm64':['darwin','arm64'],'linux-x64':['linux','amd64'],'linux-arm64':['linux','arm64']}[platform];
 if(!target)throw Error('Unsupported subscription parser platform');
 const output=path.join(root,'.native-deps/subscription-parser');fs.mkdirSync(output,{recursive:true});
 const executable=path.join(output,'agentgo-subscription-'+platform),manifest=executable+'.json',inputs=subscriptionInputsHash();
 try {const m=JSON.parse(fs.readFileSync(manifest));if(m.inputs===inputs&&m.sha256===sha(fs.readFileSync(executable)))return {executable};}catch{}
 await prepareSubscriptionSource({offline});
 const go=process.env.GO||'go';
 const env={...process.env,CGO_ENABLED:'0',GOTOOLCHAIN:'local',...(offline?{GOPROXY:'off'}:{})};
 command(go,['test','./component/agentgosubscription','-count=1'],source,env);
 command(go,['build','-trimpath','-buildvcs=false','-ldflags=-s -w','-o',executable+'.pending','./cmd/agentgo-subscription'],source,{...env,GOOS:target[0],GOARCH:target[1],GOAMD64:'v1'});
 fs.renameSync(executable+'.pending',executable);fs.chmodSync(executable,0o700);
 fs.writeFileSync(manifest,JSON.stringify({inputs,sha256:sha(fs.readFileSync(executable))}));
 return {executable};
}
