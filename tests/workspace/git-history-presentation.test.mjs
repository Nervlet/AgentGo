import test from 'node:test';
import assert from 'node:assert/strict';
import { loadEts } from '../helpers/ets-loader.mjs';
const { gitRefLabels, gitCommitDate, gitHistoryRowHeight, gitHistoryListWidth } = loadEts('entry/src/main/ets/features/workspace/model/GitHistoryPresentation.ets');
const plain = value => JSON.parse(JSON.stringify(value));
test('HEAD is explicit and first, while branch slashes and tag names remain intact', () => {
 assert.deepEqual(plain(gitRefLabels('origin/main, tag: release/1.0, HEAD -> feature/api, feature/api')), [
  {name:'feature/api', kind:'head', current:true}, {name:'origin/main',kind:'branch',current:false},
  {name:'release/1.0',kind:'tag',current:false}, {name:'feature/api',kind:'branch',current:false}]);
 assert.deepEqual(plain(gitRefLabels('HEAD')), [{name:'HEAD',kind:'head',current:true}]);
 assert.deepEqual(plain(gitRefLabels('')), []);
});
test('dated metadata and row geometry remain usable with refs and large UI fonts', () => {
 const stamp = new Date(2026, 8, 15, 12).getTime()/1000;
 assert.equal(gitCommitDate(stamp), '2026/09/15'); assert.equal(gitCommitDate(NaN), '');
 const plainCommit = {refs:''}, refCommit = {refs:'HEAD -> main'};
 for (const size of [12,14,20]) {
  assert(gitHistoryRowHeight(plainCommit,size) >= 44);
  assert(gitHistoryRowHeight(refCommit,size) > gitHistoryRowHeight(plainCommit,size));
 }
 assert(gitHistoryRowHeight(refCommit,20) > gitHistoryRowHeight(refCommit,12));
});
test('history occupies a readable left column in wide windows and the full narrow pane', () => {
 for (const width of [240,320,460,619]) assert.equal(gitHistoryListWidth(width), width);
 for (const width of [620,720,1000,1600]) {
  const list=gitHistoryListWidth(width); assert(list>=300 && list<=440); assert(list<width/2);
 }
});
