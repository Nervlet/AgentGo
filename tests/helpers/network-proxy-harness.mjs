import {loadEts} from './ets-loader.mjs';
export const models=loadEts('entry/src/main/ets/core/network/NetworkProxyModels.ets',{'@kit.ArkTS':{url:{URL:{parseURL:s=>new URL(s)}}}});
const {NetworkProxyConfig,NetworkProxyStatus}=models;
export const enabled=(more={})=>({...new NetworkProxyConfig(),enabled:true,subscriptionContent:'proxies: []',...more});
export function harness(saved={}, {downloaded=async()=>{}}={}) {
 const disk=new Map(Object.entries(saved)),calls=[],remoteCalls=[],downloadRequests=[];let writeError=false,startError=false,running=false,chosen='node-a',downloads=0,downloadError,normalizeError,normalizedContent;
 class Store {async load(t){return structuredClone(disk.get(t)??new NetworkProxyConfig());}async save(t,c){if(writeError)throw Error('disk full');disk.set(t,structuredClone(c));}}
 class Native {
 async normalize(content){calls.push(["normalize",content]);if(normalizeError)throw normalizeError;return normalizedContent??content;}
 async apply(c){calls.push(['apply',structuredClone(c)]);if(startError&&c.enabled)throw Error('start failed');running=c.enabled;chosen=c.selectedNode||'node-a';return this.status();}
 configuration(){return running?{url:'http://127.0.0.1:12345'}:'no-proxy';}
 async status(){return {...new NetworkProxyStatus(),state:running?'running':'disabled',node:chosen,nodes:[{name:'node-a',type:'http',delay:-1},{name:'node-b',type:'http',delay:-1}]};}
 async select(n){chosen=n;return this.status();} async test(){return this.status();}async dispose(){running=false;calls.push(['dispose']);}
 }
 let remoteConfig={...new NetworkProxyConfig(),...structuredClone(saved['ssh-1']??{})};
 class RemoteError extends Error{constructor(code,message){super(message);this.code=code;}}
 class Remote{async request(host,method,params){remoteCalls.push(structuredClone({host,method,params}));
  if(['plugins.configure','plugins.select','plugins.update'].includes(method)){
   if(params.proxyRevision!==(remoteConfig.revision??0))throw new RemoteError('REVISION_CONFLICT','Refresh before saving.');
   const revision=remoteConfig.revision??0;
   if(params.config)remoteConfig=models.mergeNetworkProxyPatch(remoteConfig,params.config);
   if(params.node)remoteConfig.selectedNode=params.node;
   remoteConfig.revision=revision+1;
  }
  return {status:remoteConfig.enabled?'ready':'disabled',enabled:remoteConfig.enabled,mode:remoteConfig.mode,
   hasSubscriptionUrl:!!remoteConfig.subscriptionUrl,hasSubscriptionContent:!!remoteConfig.subscriptionContent,
   proxyRevision:remoteConfig.revision??0,selectedNode:remoteConfig.selectedNode||'remote-node',updatedAt:123,nodes:[{name:'remote-node',type:'http'}]};}dispose(){}}
 const {NetworkProxyRuntime:runtime}=loadEts('entry/src/main/ets/core/network/NetworkProxyRuntime.ets',{
 '../agent/AgentRpcClient':{AgentRemoteError:RemoteError},
 '../credentials/CredentialRuntime':{CredentialRuntime:{configure(){}}},'./NetworkProxyModels':models,'./NetworkProxyStore':{NetworkProxyStore:Store},'./NetworkProxyNative':{NetworkProxyNative:Native},'./NetworkProxyRemote':{NetworkProxyRemote:Remote},'./NetworkProxySubscription':{fetchProxySubscription:async(address,proxy)=>{downloadRequests.push({address,proxy});downloads++;await downloaded();if(downloadError)throw downloadError;return 'downloaded-yaml';}}
 });
 runtime.configure({filesDir:'/private'});runtime.setHosts([{id:'ssh-1',hostname:'host',port:22,username:'me'}]);
 return {runtime,disk,calls,remoteCalls,set remoteConfig(value){remoteConfig=structuredClone(value);},get remoteConfig(){return structuredClone(remoteConfig);},downloadRequests,set normalizeError(v){normalizeError=v;},set normalizedContent(v){normalizedContent=v;},set downloadError(v){downloadError=v;},set writeError(v){writeError=v;},set startError(v){startError=v;},get downloads(){return downloads;},get running(){return running;},get chosen(){return chosen;}};
}
