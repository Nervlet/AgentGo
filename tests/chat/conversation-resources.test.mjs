import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { createRequire } from 'node:module';
import { runInNewContext } from 'node:vm';
import { test } from 'node:test';
import { loadEts } from '../helpers/ets-loader.mjs';
const require=createRequire(import.meta.url);
const ts=require('/Applications/DevEco-Studio.app/Contents/tools/hvigor/hvigor/node_modules/typescript/lib/typescript.js');
const resources=loadEts('entry/src/main/ets/features/chat/model/ConversationResources.ets');
const plain=value=>JSON.parse(JSON.stringify(value));
const catalog=[
 {id:'skill-review',kind:'skill',name:'Code Review',description:'检查代码风险',path:'/work/.pi/skills/review/SKILL.md',command:'/skill:review'},
 {id:'prompt-tests',kind:'prompt',name:'Tests',description:'Review failures and add tests',path:'/work/.pi/prompts/tests.md',command:'/tests'},
 {id:'skill-ui',kind:'skill',name:'Mobile UI',description:'检查折叠屏布局',path:'/work/.pi/skills/ui/SKILL.md',command:'/skill:ui'}
];
test('resources filter by type and all case-insensitive words without mutating the remote catalog',()=>{
 assert.deepEqual(plain(resources.resourceItems(catalog,'all',' REVIEW ')).map(item=>item.id),['skill-review','prompt-tests']);
 assert.deepEqual(plain(resources.resourceItems(catalog,'skill','code 风险')).map(item=>item.id),['skill-review']);
 assert.deepEqual(plain(resources.resourceItems(catalog,'prompt','review tests')).map(item=>item.id),['prompt-tests']);
 assert.deepEqual(plain(resources.resourceItems(catalog,'all','no-match')),[]);
 assert.equal(catalog.length,3);
});
test('selecting a resource preserves the complete draft, is idempotent, and never interprets resource text as a send',()=>{
 const draft='请保留这段文字\n以及第二行';
 assert.equal(resources.insertResourceCommand(draft,'/skill:review'),'/skill:review '+draft);
 for(const text of ['/skill:review','  /skill:review existing','/skill:review\nnew line'])
  assert.equal(resources.insertResourceCommand(text,'/skill:review'),text);
 for(const invalid of ['send now','/skill:review then-send','/skill:review\n/send'])
  assert.equal(resources.insertResourceCommand(draft,invalid),draft);
});
function controller() {
 const source=readFileSync(new URL('../../entry/src/main/ets/features/chat/components/ComposerActions.ets',import.meta.url),'utf8');
 const logic=source.replace(/^  @Builder\b[\s\S]*?^  }\r?$/gm,'').replace(/^  build\(\) \{[\s\S]*?^  }\r?$/gm,'')
  .replace(/@(Watch|StorageProp)\([^\r\n)]*\)[ \t]*/g,'').replace(/@(Component|Prop|State)\b[ \t]*/g,'')
  .replace(/^export struct ComposerActions\s*\{/m,'export class ComposerActions {');
 const compiled=ts.transpileModule(logic,{fileName:'ComposerActions.logic.ts',reportDiagnostics:true,
  compilerOptions:{module:ts.ModuleKind.CommonJS,target:ts.ScriptTarget.ES2020}});
 assert.deepEqual(compiled.diagnostics.filter(item=>item.category===ts.DiagnosticCategory.Error),[]);
 const module={exports:{}};
 runInNewContext(compiled.outputText,{module,exports:module.exports,require(name){if(name==='../model/ConversationResources')return resources;throw Error('Unexpected dependency '+name);},
  Scroller:class {scrollToIndex(){}},console});
 return new module.exports.ComposerActions();
}
function deferred(){let resolve,reject;const promise=new Promise((yes,no)=>{resolve=yes;reject=no;});return {promise,resolve,reject};}
test('loading and errors are surfaced and only the latest resource reload may update the picker',async()=>{
 const picker=controller(),first=deferred(),second=deferred();let calls=0;
 picker.onResources=()=>++calls===1?first.promise:second.promise;
 const old=picker.reload();assert.equal(picker.loading,true);const current=picker.reload();
 second.resolve(catalog);await current;assert.equal(picker.loading,false);assert.equal(picker.resources.length,3);
 first.reject(Error('stale old host'));await old;assert.equal(picker.error,'');assert.equal(picker.resources.length,3);
 picker.onResources=async()=>{throw Error('SSH reconnect needed');};await picker.reload();
 assert.equal(picker.error,'SSH reconnect needed');assert.equal(picker.loading,false);
 picker.onResources=async()=>[];await picker.reload();assert.equal(picker.error,'');assert.equal(picker.resources.length,0);
});
test('late requests from a removed task cannot populate the replacement task or reopen its picker',async()=>{
 const old=controller(),next=controller(),waiting=deferred();old.taskId='old';next.taskId='next';
 old.onResources=()=>waiting.promise;const request=old.reload();old.aboutToDisappear();
 next.query='work in progress';next.pickerOpen=false;next.resources=[catalog[2]];
 waiting.resolve(catalog);await request;
 assert.equal(old.resources.length,0);assert.equal(next.resources.length,1);assert.equal(next.query,'work in progress');assert.equal(next.pickerOpen,false);
});
test('selecting an available command only edits the draft and disabled or stale rows do nothing',()=>{
 const picker=controller();let draft='正在编辑的内容',sends=0;const selected=[];
 picker.resources=catalog;picker.pickerOpen=true;picker.onCommand=command=>{selected.push(command);draft=resources.insertResourceCommand(draft,command);};
 picker.onSend=()=>sends++;
 picker.choose(catalog[0]);assert.equal(draft,'/skill:review 正在编辑的内容');assert.equal(picker.pickerOpen,false);assert.equal(sends,0);
 picker.actionsEnabled=false;picker.choose(catalog[1]);assert.equal(selected.length,1);
 picker.actionsEnabled=true;picker.choose({...catalog[0],command:'/another'});assert.equal(selected.length,1);
 picker.choose(catalog[0]);assert.equal(draft,'/skill:review 正在编辑的内容');assert.equal(sends,0);
});
test('resize preserves a loaded picker query filter open state and chosen draft',()=>{
 const picker=controller();picker.taskId='task';picker.query='代码';picker.kind='skill';picker.pickerOpen=true;picker.resources=catalog;
 picker.availableWidth=1000;picker.availableHeight=600;const before=plain(picker.items());
 picker.availableWidth=280;picker.availableHeight=420;
 assert.deepEqual(plain(picker.items()),before);assert.equal(picker.pickerOpen,true);assert.equal(picker.query,'代码');assert.equal(picker.kind,'skill');
 assert.ok(picker.menuWidth()<=picker.availableWidth);assert.ok(picker.panelWidth()<=picker.availableWidth);
});

test('changing the task on a reused controller invalidates its request and clears only task-owned state',async()=>{
 const picker=controller();picker.taskId='old';picker.aboutToAppear();picker.query='old search';picker.kind='skill';picker.resources=catalog;picker.pickerOpen=true;
 const pending=deferred();picker.onResources=()=>pending.promise;const request=picker.reload();
 picker.taskId='new';picker.onTaskChanged();assert.equal(picker.loading,false);assert.equal(picker.pickerOpen,false);assert.equal(picker.query,'');assert.equal(picker.kind,'all');
 pending.resolve(catalog);await request;assert.equal(picker.resources.length,0);
 picker.query='preserved';picker.pickerOpen=true;picker.availableWidth=800;picker.onTaskChanged();
 assert.equal(picker.query,'preserved');assert.equal(picker.pickerOpen,true);
});
test('short resource sheets reserve the header and use one bounded scroll body for every content state',()=>{
 const picker=controller();for(const height of [240,280,360,700]){picker.availableHeight=height;assert.ok(picker.bodyHeight()+76<=height);assert.ok(picker.bodyHeight()>=80);}
 picker.resources=catalog;picker.loading=true;let commands=0;picker.onCommand=()=>commands++;
 picker.choose(catalog[0]);assert.equal(commands,0);
 picker.loading=false;picker.error='offline';picker.choose(catalog[0]);assert.equal(commands,0);
 picker.error='';picker.aboutToDisappear();picker.choose(catalog[0]);assert.equal(commands,0);
});
