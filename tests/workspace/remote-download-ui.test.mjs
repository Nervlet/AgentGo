import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { runInNewContext } from 'node:vm';
import { compileArkUIController } from '../helpers/arkui-controller.mjs';
import { loadEts } from '../helpers/ets-loader.mjs';
const source=readFileSync(new URL('../../entry/src/main/ets/features/workspace/components/RemoteWorkspacePane.ets',import.meta.url),'utf8');
const code=compileArkUIController(source,'RemoteWorkspacePane');
const api=loadEts('entry/src/main/ets/features/workspace/service/RemoteFileDownload.ets');
function setup(){
 const calls=[],listeners=new Set(),state=api.emptyDownloadView();
 const view={rootPath:'/real root',filePath:'folder/binary.bin',entries:[],path:'folder'};
 const download={subscribe(fn){listeners.add(fn);fn(state);return()=>listeners.delete(fn);},start(...args){calls.push(args);state.busy=true;listeners.forEach(fn=>fn({...state}));},cancel(){assert.fail('layout must not cancel downloads');}};
 const handle={download,editor:{subscribe(fn){fn({requiresInteraction:false});return()=>{};}},controller:{subscribe(fn){fn({...view});return()=>{};},activate(){},refresh(){}},connection:{subscribe(){return()=>{};}}};
 const dependencies={
  '../service/RemoteWorkspaceRuntime':{RemoteWorkspaceRuntime:{hostKey:host=>host.id,open:()=>handle}},
  '../service/RemoteWorkspaceController':{emptyWorkspaceView:()=>({...view,filePath:'',rootPath:''})},
  '../service/RemoteFileDownload':api,'../model/RemoteWorkspaceModels':{displayPath:s=>s},
  '../../chat/service/ChatTextSelection':{ChatTextSelection:{dismiss(){}}},
  '../../../core/credentials/CredentialRuntime':{CredentialRuntime:{vault:()=>({list:async()=>[]})}}
 };
 const result={exports:{}};runInNewContext(code,{exports:result.exports,Scroller:class{scrollTo(){}},require(name){assert.ok(name in dependencies,name);return dependencies[name];}});
 const pane=new result.exports.RemoteWorkspacePane();pane.host={id:'host-a'};pane.workspaceId='project';pane.directory='/real root';pane.getUIContext=()=>({getHostContext:()=>({})});pane.aboutToAppear();
 return{pane,calls,listeners};
}
test('preview download captures the original path even for binary/failed previews; folding and unmount do not cancel it',()=>{
 const h=setup();h.pane.view.fileError='binary preview unavailable';h.pane.startDownload();assert.deepEqual(h.calls,[['/real root','folder/binary.bin']]);
 h.pane.startDownload();assert.equal(h.calls.length,1);
 for(const width of [320,900,390])h.pane.widthValue=width;assert.equal(h.pane.downloadState.busy,true);
 h.pane.aboutToDisappear();assert.equal(h.listeners.size,0);h.pane.aboutToAppear();assert.equal(h.pane.downloadState.busy,true);h.pane.aboutToDisappear();
});
test('download entry is disabled without a resolved directory or in the background',()=>{
 const h=setup();h.pane.view.rootPath='';h.pane.startDownload();h.pane.view.rootPath='/root';h.pane.foreground=false;h.pane.startDownload();assert.equal(h.calls.length,0);h.pane.aboutToDisappear();
 assert.match(source,/accessibilityText\('下载完整文件到手机'\)/);assert.match(source,/remote-download-cancel/);
});
