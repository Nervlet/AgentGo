import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { test } from 'node:test';
import { compileArkUIController } from '../helpers/arkui-controller.mjs';
import { runEts } from '../helpers/ets-loader.mjs';
import { memorySettingsDrafts } from '../helpers/settings-drafts-harness.mjs';
const source=readFileSync(new URL('../../entry/src/main/ets/features/settings/components/FeaturePage.ets',import.meta.url),'utf8');
const compiled=compileArkUIController(source,'FeaturePage');
function harness(feature='web-access'){
 const drafts=memorySettingsDrafts(),result={exports:{}};
 runEts(compiled,{exports:result.exports,require(name){assert.equal(name,'../../../core/storage/SettingsDrafts');return{SettingsDrafts:drafts};}});
 const page=new result.exports.FeaturePage();page.feature=feature;page.hosts=[{id:'ssh-1',name:'A'},{id:'ssh-2',name:'B'},{id:'gone',name:'C',removed:true}];
 return {page,drafts,Page:result.exports.FeaturePage};
}

test('SSH features remember the selected device and fall back to the first host when it is removed',()=>{
 const h=harness();h.page.aboutToAppear();
 assert.deepEqual([...h.page.targetOptions()],['A','B']);assert.equal(h.page.targetId,'ssh-1');assert.equal(h.page.targetIndex(),0);
 h.page.selectTarget(1);assert.equal(h.page.targetId,'ssh-2');assert.equal(h.page.targetIndex(),1);
 const reopened=new h.Page();reopened.feature='browser-use';reopened.hosts=h.page.hosts;reopened.aboutToAppear();assert.equal(reopened.targetId,'ssh-2');
 reopened.hosts=[{id:'ssh-1',name:'A'}];reopened.hostsChanged();assert.equal(reopened.targetId,'ssh-1');
 reopened.hosts=[];reopened.hostsChanged();assert.equal(reopened.targetId,'');
});

test('each feature has its own title and On-device Linux needs no SSH device',()=>{
 for(const [feature,title] of [['local-linux','本机 Linux'],['web-access','网页访问'],['browser-use','浏览器操作']]){
  const h=harness(feature);assert.equal(h.page.title(),title);assert.equal(h.page.local(),feature==='local-linux');
 }
});

test('pending feature changes keep the device but never block leaving',()=>{
 const h=harness(),states=[],allowed=[],cancelled=[];h.page.aboutToAppear();
 h.page.onEditorState=state=>states.push(state);h.page.onLeaveAllowed=id=>allowed.push(id);h.page.onLeaveCancelled=id=>cancelled.push(id);
 h.page.busyChanged(true);
 h.page.selectTarget(1);assert.equal(h.page.targetId,'ssh-1');
 h.page.leaveRequest=3;h.page.requestLeave();assert.deepEqual(cancelled,[]);assert.deepEqual(allowed,[3]);
 h.page.busyChanged(false);h.page.leaveRequest=4;h.page.requestLeave();assert.deepEqual(allowed,[3,4]);
 h.page.aboutToDisappear();assert.equal(states.at(-1).busy,false);
});
