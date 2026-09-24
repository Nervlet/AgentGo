import assert from 'node:assert/strict';
import { test } from 'node:test';
import { readFileSync } from 'node:fs';
import { createRequire } from 'node:module';
import { runInNewContext } from 'node:vm';
const require=createRequire(import.meta.url);
const ts=require('/Applications/DevEco-Studio.app/Contents/tools/hvigor/hvigor/node_modules/typescript/lib/typescript.js');
const source=readFileSync(new URL('../../entry/src/main/ets/features/terminal/components/TerminalPane.ets',import.meta.url),'utf8');
const logic=source.replace(/^  @Builder\b[\s\S]*?^  }\r?$/gm,'').replace(/^  build\(\) \{[\s\S]*?^  }\r?$/gm,'')
  .replace(/@(StorageProp|Watch)\([^\r\n)]*\)[ \t]*/g,'').replace(/@(Component|Prop|State)\b[ \t]*/g,'')
  .replace('export struct TerminalPane','export class TerminalPane');
const compiled=ts.transpileModule(logic,{compilerOptions:{module:ts.ModuleKind.CommonJS,target:ts.ScriptTarget.ES2020},reportDiagnostics:true});
assert.deepEqual(compiled.diagnostics.filter(d=>d.category===ts.DiagnosticCategory.Error),[]);
const flush=async()=>{for(let i=0;i<12;i++)await Promise.resolve();};
function harness(){
  const calls={focus:0,keyboard:0,handled:[],code:[]};const timers=new Map();let sequence=0;
  const behavior={script:async()=> 'true',keyboard:async()=>{}};
  class Controller{requestFocus(){calls.focus++;}runJavaScript(code){calls.code.push(code);return code.includes('focus()') ? behavior.script(code) : Promise.resolve('');}}
  const dependencies={
    '@kit.ArkWeb':{webview:{WebviewController:Controller}},
    '@kit.IMEKit':{inputMethod:{getController:()=>({showTextInput:()=>{calls.keyboard++;return behavior.keyboard();},stopInputSession:async()=>{}})}},
    '../../../core/settings/TerminalPreferences':{defaultTerminalPreferences:()=>({})},
    '../service/TerminalBridge':{TerminalBridge:class{}},
    '../service/TerminalViewStateStore':{TerminalViewStateStore:{}},
    '../service/TerminalLinkService':{validateTerminalLink:()=>undefined},
    '../../../core/credentials/CredentialRuntime':{CredentialRuntime:{}},
    '../../../core/ssh/SshRuntime':{SshRuntime:{manager:()=>({setViewVisible(){},ensureConnected(){}})}}
  };
  const module={exports:{}};
  runInNewContext(compiled.outputText,{exports:module.exports,require(name){assert.ok(name in dependencies,name);return dependencies[name];},
    setTimeout(fn){timers.set(++sequence,fn);return sequence;},clearTimeout(id){timers.delete(id);}});
  const pane=new module.exports.TerminalPane();pane.host={removed:false};pane.active=true;pane.state={phase:'ready'};
  pane.webReady=true;pane.webPainted=true;pane.onFocusHandled=id=>calls.handled.push(id);
  pane.getUIContext=()=>({getFocusController:()=>({clearFocus(){}})});
  const request=id=>{pane.focusRequest=id;pane.onFocusRequestChanged();};
  const tick=async()=>{const work=[...timers.values()];timers.clear();work.forEach(fn=>fn());await flush();};
  return{pane,calls,behavior,timers,request,tick};
}

test('explicit input focus waits for connection and painted Web, then acknowledges exactly once',async()=>{
  const h=harness();h.pane.webReady=false;h.pane.webPainted=false;h.pane.state.phase='connecting';h.request(1);await h.tick();
  assert.equal(h.calls.focus,0);h.pane.webReady=true;h.pane.webPainted=true;h.pane.scheduleTerminalFocus();await h.tick();assert.equal(h.calls.focus,0);
  h.pane.state.phase='ready';h.pane.scheduleTerminalFocus();await h.tick();
  assert.equal(h.calls.focus,1);assert.equal(h.calls.keyboard,1);assert.deepEqual(h.calls.handled,[1]);
  h.pane.scheduleTerminalFocus();await h.tick();assert.equal(h.calls.focus,1);
});

test('backgrounding or leaving the terminal cancels delayed focus and never opens the keyboard later',async()=>{
  const h=harness();let resolve;h.behavior.script=()=>new Promise(r=>{resolve=r;});h.request(1);await h.tick();
  h.pane.visibleInWorkspace=false;h.pane.onVisibilityChanged();resolve('true');await flush();
  assert.equal(h.calls.keyboard,0);assert.deepEqual(h.calls.handled,[1]);
  h.pane.visibleInWorkspace=true;h.pane.onVisibilityChanged();await h.tick();assert.equal(h.calls.focus,1);
});

test('cancelling a queued request prevents even native focus, while a new explicit click can focus again',async()=>{
  const h=harness();h.request(1);h.request(0);await h.tick();assert.equal(h.calls.focus,0);
  h.request(2);await h.tick();assert.equal(h.calls.focus,1);assert.deepEqual(h.calls.handled,[2]);
  h.request(3);await h.tick();assert.equal(h.calls.focus,2);assert.deepEqual(h.calls.handled,[2,3]);
});

test('input-client attachment retries are bounded and a burst of output cannot overlap them',async()=>{
  const h=harness();let resolve;h.behavior.script=()=>new Promise(r=>{resolve=r;});h.behavior.keyboard=async()=>{throw Error('client not attached');};
  h.request(1);await h.tick();for(let i=0;i<8;i++)h.pane.scheduleTerminalFocus();assert.equal(h.timers.size,0);
  resolve('true');await flush();h.behavior.script=async()=> 'true';await h.tick();await h.tick();await h.tick();
  assert.equal(h.calls.focus,3);assert.equal(h.calls.keyboard,3);assert.deepEqual(h.calls.handled,[1]);assert.equal(h.timers.size,0);
});

test('read-only terminal history never gains input focus',async()=>{
  const h=harness();h.pane.host.removed=true;h.request(1);await h.tick();assert.equal(h.calls.focus,0);assert.equal(h.calls.keyboard,0);
});

test('a newer focus request cannot be consumed by an older asynchronous Web reply',async()=>{
  const h=harness();let oldReply;h.behavior.script=()=>new Promise(r=>{oldReply=r;});h.request(1);await h.tick();
  h.behavior.script=async()=> 'true';h.request(2);await h.tick();oldReply('true');await flush();
  assert.equal(h.calls.keyboard,1);assert.deepEqual(h.calls.handled,[2]);assert.equal(h.timers.size,0);
});
