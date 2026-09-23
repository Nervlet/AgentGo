import test from 'node:test';
import assert from 'node:assert/strict';
import {loadEts} from '../helpers/ets-loader.mjs';
function setup(){let serial=0,requests=0,expire;const cancelled=[],changes=[],timers=new Map();
 const {BackgroundExecution}=loadEts('entry/src/main/ets/core/application/BackgroundExecution.ets',{}, {setTimeout:(fn,ms)=>{timers.set(++serial,{fn,ms});return serial;},clearTimeout:id=>timers.delete(id)});
 const driver={request:fn=>{requests++;expire=fn;return {id:requests,duration:180000};},cancel:id=>cancelled.push(id)};
 const runtime=new BackgroundExecution(driver,value=>changes.push(value));return {runtime,driver,cancelled,changes,timers,requests:()=>requests,expire:()=>expire()};}
test('active work survives leaving the app within the granted quota and releases it when finished',()=>{const h=setup();h.runtime.activity('run',true);h.runtime.foreground(false);assert.equal(h.requests(),1);assert.equal(h.runtime.allowed(),true);h.runtime.activity('run',false);assert.equal(h.runtime.allowed(),false);assert.deepEqual(h.cancelled,[1]);});
test('quota exhaustion pauses once without silently renewing and a new foreground visit can resume',()=>{const h=setup();h.runtime.activity('run',true);h.runtime.foreground(false);h.expire();assert.equal(h.runtime.allowed(),false);assert.deepEqual(h.changes,[false]);h.runtime.activity('new',true);assert.equal(h.requests(),1);h.runtime.foreground(true);assert.equal(h.runtime.allowed(),true);assert.deepEqual(h.cancelled,[1]);h.runtime.foreground(false);assert.equal(h.requests(),2);h.runtime.dispose();assert.deepEqual(h.cancelled,[1,2]);});
test('permission or quota denial pauses execution without retry loops',()=>{const h=setup();h.driver.request=()=>{throw Error('quota exhausted');};h.runtime.activity('run',true);h.runtime.foreground(false);assert.equal(h.runtime.allowed(),false);assert.deepEqual(h.changes,[false]);h.runtime.dispose();});
