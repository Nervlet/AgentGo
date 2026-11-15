import { zh } from '../helpers/localization.mjs';
import test from 'node:test';
import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import { runEts } from '../helpers/ets-loader.mjs';
import {compileArkUIController} from '../helpers/arkui-controller.mjs';
import {loadEts} from '../helpers/ets-loader.mjs';
function page(width=900, localeState){
 const globals={__testLocaleState:localeState};
 const model=loadEts('entry/src/main/ets/core/workspace/WorkbenchModels.ets',{},globals);
 const tree=loadEts('entry/src/main/ets/features/archives/model/ArchiveTree.ets',{'../../../core/workspace/WorkbenchModels':model},globals);
 const code=compileArkUIController(readFileSync(new URL('../../entry/src/main/ets/features/archives/components/ArchivedSessionsPage.ets',import.meta.url),'utf8'),'ArchivedSessionsPage');
 const module={exports:{}};class Scroller { resets=0; scrollTo(){this.resets++;} }
 runEts(code,{...globals,exports:module.exports,require(name){if(name==='../../../core/workspace/WorkbenchModels')return model;assert.equal(name,'../model/ArchiveTree');return tree;},Scroller,ListScroller:Scroller});
 const page=new module.exports.ArchivedSessionsPage();page.availableWidth=width;page.hosts=[{id:'host',name:'Machine'}];
 page.projects=[{id:'project',name:'Project'}];page.tasks=[{id:'a',scope:'project',hostId:'host',projectId:'project',directory:'/code',title:'A',archived:true},
 {id:'b',scope:'project',hostId:'host',projectId:'project',directory:'/code',title:'B',archived:true}];return page;
}
test('archive detail preserves selection, query and scroll through folding, renaming, filtering and partial restore',()=>{
 const p=page();p.aboutToAppear();const key=p.selectedKey, resets=p.sessionScroller.resets;p.query='no match';
 for(const width of [390,980]){p.availableWidth=width;p.reconcileSelection();assert.equal(p.selectedKey,key);assert.equal(p.query,'no match');assert.equal(p.sessionScroller.resets,resets);}
 p.hosts[0].name='Renamed machine';p.projects[0].name='Renamed project';p.reconcileSelection();
 assert.equal(p.selectedName,'Renamed project');assert.equal(p.selectedHost,'Renamed machine');assert.equal(p.selectedKey,key);
 p.tasks[0].archived=false;p.reconcileSelection();assert.equal(p.selectedKey,key);
 p.availableWidth=390;p.tasks[1].archived=false;p.reconcileSelection();assert.equal(p.selectedKey,'');assert.equal(p.selectedName,'');
});
test('optimistic deletion keeps detail during persistence; rollback retains the continuation and success clears empty groups',()=>{
 const p=page(390);p.select(p.machines()[0].locations[0],p.machines()[0]);const key=p.selectedKey,original=p.tasks;
 p.busy=true;p.tasks=[];p.reconcileSelection();assert.equal(p.selectedKey,key);
 p.tasks=original;original[0].deletion={stage:'local_pending',hostname:'original'};p.busy=false;p.reconcileSelection();assert.equal(p.selectedKey,key);
 assert.equal(p.canRestore(original[0]),false);assert.equal(p.restorableSessions().length,1);
 p.tasks=[];p.reconcileSelection();assert.equal(p.selectedKey,'');assert.equal(p.machines().length,0);
});
test('delete confirmation warns only when all project records including drafts are selected',async()=>{
 const p=page();assert.match(p.lastRecordWarning(['a','b']),/项目入口和绑定/);
 p.tasks.push({id:'draft',projectId:'project',archived:false,draft:'keep'});assert.equal(p.lastRecordWarning(['a','b']),'');
 p.tasks[0].deletion={stage:'local_pending',hostname:'original'};let dialog;
 p.getUIContext=()=>({getPromptAction:()=>({showDialog:async value=>{dialog=value;return {index:0};}})});
 await p.requestDelete(p.tasks[0]);assert.equal(dialog.title,zh('chat_continue_cleaning_up_this_chat'));assert.match(dialog.message,/远端 Pi 会话已删除/);assert.equal(p.confirming,false);
 p.hosts=[];assert.equal(p.canRestore(p.tasks[1]),false);
});


test('switching archive language keeps selection, search, scroll and user names while refreshing global labels',()=>{
 const locale={language:'zh-CN'},p=page(900,locale);
 const manual={id:'manual',scope:'global',title:'新会话',titleSource:'manual',archived:true};
 const placeholder={id:'placeholder',scope:'global',title:'新会话',titleSource:'placeholder',archived:true};
 p.tasks.push(manual,placeholder);p.selectGlobal();p.query='keep query';
 const resets=p.sessionScroller.resets;
 assert.equal(p.selectedName,zh('chat_global_chat'));assert.equal(p.taskTitle(placeholder),zh('app_new_session_105'));
 locale.language='en';p.appLanguageRevision++;p.onLanguageChanged();
 assert.equal(p.selectedKey,'global');assert.equal(p.selectedName,'Global chat');assert.equal(p.selectedHost,'This device');
 assert.equal(p.query,'keep query');assert.equal(p.sessionScroller.resets,resets);
 assert.equal(p.taskTitle(placeholder),'New session');assert.equal(p.taskTitle(manual),zh('app_new_session_105'));
 assert.equal(placeholder.title,zh('app_new_session_105'));assert.equal(manual.title,zh('app_new_session_105'));
});
