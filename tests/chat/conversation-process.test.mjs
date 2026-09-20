import assert from 'node:assert/strict';
import { test } from 'node:test';
import { readFileSync } from 'node:fs';
import { createRequire } from 'node:module';
import { runInNewContext } from 'node:vm';
import { loadEts } from '../helpers/ets-loader.mjs';
import { presentationModel, dataOperations } from '../helpers/conversation-list-model.mjs';
const model=loadEts('entry/src/main/ets/features/chat/model/ConversationProcessData.ets',{}, {DataOperationType:dataOperations});
const block=(id)=>new presentationModel.ChatContentBlockState(id,{type:'toolCall',toolName:'bash',status:'running'});

test('live viewport grows up to three rows and 1000 calls retain stable lazy items',()=>{
 assert.deepEqual([0,1,2,3,4,1000].map(model.processViewportHeight),[0,44,96,148,148,148]);
 const data=new model.ConversationProcessData(),changes=[];
 data.registerDataChangeListener({onDatasetChange:ops=>changes.push(...ops)});
 const items=Array.from({length:1000},(_,i)=>block('tool-'+i));data.update(items);
 assert.equal(data.totalCount(),1000);assert.equal(data.getData(700),items[700]);changes.length=0;
 items[999].update({type:'toolCall',toolName:'bash',status:'completed'});data.update(items);
 assert.equal(changes.length,0);
 data.update(items.concat(block('tool-1000')));assert.equal(changes.length,1);
 assert.deepEqual(JSON.parse(JSON.stringify(changes[0])),{type:'add',index:1000,count:1});
 data.update(items.slice(0,2));assert.equal(data.totalCount(),2);assert.equal(data.getData(0),items[0]);
});

const source=readFileSync(new URL('../../entry/src/main/ets/features/chat/components/ConversationProcess.ets',import.meta.url),'utf8');
const logic=source.replace(/^  build\(\) \{[\s\S]*?^  }\r?$/gm,'')
 .replace(/@Watch\([^\r\n)]*\)[ \t]*/g,'').replace(/@(Component|ObjectLink|Prop)\b[ \t]*/g,'')
 .replace('export struct ConversationProcess','export class ConversationProcess');
const ts=createRequire(import.meta.url)('/Applications/DevEco-Studio.app/Contents/tools/hvigor/hvigor/node_modules/typescript/lib/typescript.js');
const code=ts.transpileModule(logic,{compilerOptions:{module:ts.ModuleKind.CommonJS,target:ts.ScriptTarget.ES2020}}).outputText;
function harness(){
 const timers=new Map(),calls=[];let id=0;
 const exports={};
 const sources={SCROLLER:1,SCROLLER_ANIMATION:2,EDGE_EFFECT:3,DRAG:4};
 runInNewContext(code,{exports,require(name){if(name==='../model/ConversationProcessData')return model;return {};},
 Scroller:class{end=true;scrollEdge(){calls.push('bottom');}isAtEnd(){return this.end;}scrollTo(o){calls.push(o.yOffset);}},
 ScrollSource:sources,Edge:{Bottom:'bottom'},setTimeout(fn){timers.set(++id,fn);return id;},clearTimeout(i){timers.delete(i);}});
 const panel=new exports.ConversationProcess();panel.message={running:true,expanded:true,items:[block('first')]};
 const flush=()=>{for(const [id,fn] of [...timers])if(timers.delete(id))fn();};
 return {panel,calls,timers,flush,sources};
}
test('live process follows new calls, respects history browsing, and cancels pending scroll on completion or disposal',()=>{
 const h=harness();h.panel.aboutToAppear();h.flush();assert.deepEqual(h.calls,['bottom']);
 h.panel.userWillScroll(h.sources.DRAG);h.panel.processChanged();h.flush();assert.equal(h.calls.length,1);
 h.panel.processScroller.end=false;h.panel.scrollStopped();h.panel.processChanged();h.flush();assert.equal(h.calls.length,1);
 h.panel.processScroller.end=true;h.panel.scrollStopped();h.panel.processChanged();h.flush();assert.equal(h.calls.length,2);
 h.panel.processChanged();h.panel.message.running=false;h.flush();assert.equal(h.calls.length,2);
 h.panel.message.running=true;h.panel.processChanged();h.panel.aboutToDisappear();h.flush();assert.equal(h.calls.length,2);
});
