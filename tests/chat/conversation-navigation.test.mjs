import { zh } from '../helpers/localization.mjs';
import assert from 'node:assert/strict';
import { test } from 'node:test';
import { loadEts } from '../helpers/ets-loader.mjs';

const clock = loadEts('entry/src/main/ets/shared/model/ClockTime.ets');
const nav = loadEts('entry/src/main/ets/features/chat/model/ConversationNavigation.ets',
  { '../../../shared/model/ClockTime': clock });
const plain = value => JSON.parse(JSON.stringify(value));
const message = (id, role, text, time = '12:34') => ({ id, role, text, time });
const anchorIds = anchors => plain(anchors.map(anchor => anchor.messageId));

test('a full directory retains mounted aliases, omits partial-page introductions and appends live questions', () => {
  const entries = Array.from({length:80},(_,i)=>({piEntryId:'native-'+i,messageIndex:i*2,role:'user',
    text:'**Question '+i+'**',preview:'<b>Answer '+i+'</b>',createdAt:'2026-10-01T09:12:00Z'}));
  const loaded = nav.conversationAnchors([
    {...message('partial-leading','assistant','Partial answer'),piEntryId:'leading'},
    {...message('transport-user','user','Question 72'),piEntryId:'native-72'},
    message('live-user','user','Live question')]);
  const anchors = nav.indexedConversationAnchors(entries,loaded);
  assert.equal(anchors.length,81);assert.equal(anchors[72].messageId,'transport-user');
  assert.equal(anchors[0].messageId,'agent-pi-native-0');assert.equal(anchors[0].label,'Question 0');
  assert.equal(anchors[0].preview,'Answer 0');assert.equal(anchors[0].time,clock.localClockTime(entries[0].createdAt));
  assert.equal(anchors.at(-1).messageId,'live-user');assert.equal(anchors.some(anchor=>anchor.messageId==='partial-leading'),false);
});

function assertSample(count, maxTicks) {
  const ticks = plain(nav.navigationTicks(count, maxTicks));
  const budget = Math.min(count, Math.max(3, Number.isFinite(maxTicks) ? Math.floor(maxTicks) : 3));
  assert.ok(ticks.length <= budget);
  assert.equal(ticks[0], 0);
  assert.equal(ticks.at(-1), budget - 1);
  assert.equal(new Set(ticks).size, ticks.length);
  ticks.forEach((tick, index) => {
    assert.equal(tick, index);
  });
  return ticks;
}

test('each user turn has a stable message anchor and its first available assistant summary', () => {
  const messages = [message('u1', 'user', '修复登录。不要改导航', '09:00'), message('a1', 'assistant', ''),
    message('s1', 'system', '执行中'), message('a2', 'assistant', '**已找到问题**，正在修复。'),
    message('u2', 'user', '接着检查目录', '09:05'), message('a3', 'assistant', '检查通过')];
  const original = structuredClone(messages);
  const anchors = nav.conversationAnchors(messages);
  assert.deepEqual(messages, original);
  assert.deepEqual(anchorIds(anchors), ['u1', 'u2']);
  assert.deepEqual(plain(anchors.map(anchor => anchor.messageIndex)), [0, 4]);
  assert.equal(anchors[0].id, 'anchor-u1');
  assert.equal(anchors[0].label, '修复登录');
  assert.equal(anchors[0].preview, '已找到问题，正在修复。');
  assert.equal(anchors[0].time, '09:00');
  messages[3].text += ' 流式内容继续追加。';
  messages.push(message('a4', 'assistant', '又一段回复'));
  const streamed = nav.conversationAnchors(messages);
  assert.deepEqual(plain(streamed.map(anchor => [anchor.id, anchor.messageIndex, anchor.label])),
    plain(anchors.map(anchor => [anchor.id, anchor.messageIndex, anchor.label])));
  assert.match(streamed[0].preview, /流式内容/);
  assert.deepEqual(original[0], messages[0]);
});

test('introductory messages remain reachable and no-user conversations have safe fallbacks', () => {
  assert.deepEqual(plain(nav.conversationAnchors([])), []);
  const beforeUser = [message('blank', 'assistant', ' \n'), message('intro', 'system', '已连接远端'),
    message('intro-reply', 'assistant', '工作区已就绪'), message('u', 'user', '开始检查')];
  const intro = nav.conversationAnchors(beforeUser);
  assert.deepEqual(anchorIds(intro), ['intro', 'u']);
  assert.equal(intro[0].messageIndex, 1);
  assert.equal(intro[0].preview, '工作区已就绪');
  assert.deepEqual(anchorIds(nav.conversationAnchors([
    message('s', 'system', '准备完成'), message('empty', 'assistant', ''),
    message('a1', 'assistant', '第一段'), message('a2', 'assistant', '第二段')
  ])), ['s', 'a1', 'a2']);
  assert.deepEqual(anchorIds(nav.conversationAnchors([
    message('empty', 'assistant', ''), message('s', 'system', '连接信息')
  ])), ['s']);
  const blank = nav.conversationAnchors([message('empty', 'assistant', ' \n\t')]);
  assert.equal(blank[0].label, zh('chat_assistant_reply')); assert.equal(blank[0].preview, '');
  const emptyUser = nav.conversationAnchors([message('u', 'user', ''), message('a', 'assistant', '等待输入')]);
  assert.deepEqual(anchorIds(emptyUser), ['u']);
  assert.equal(emptyUser[0].label, zh('chat_new_message')); assert.equal(emptyUser[0].preview, '等待输入');
});

test('navigation labels handle Markdown, code, blank lines, HTML and long Unicode text as plain excerpts', () => {
  const anchors = nav.conversationAnchors([
    message('u', 'user', '# **检查连接**\n\n请看 [配置](https://example.com) 和 ![截图](x.png)'),
    message('a', 'assistant', '```sh\ncat ~/.ssh/id_ed25519.pub\n```\n<script>alert(1)</script><b>成功</b>\n- **已连接** &amp; 可用')
  ]);
  assert.equal(anchors[0].label, '检查连接');
  assert.equal(anchors[0].preview, 'cat ~/.ssh/id_ed25519.pub 成功 已连接 & 可用');
  assert.doesNotMatch(anchors[0].preview, /script|alert|<b>|```/);
  const links = nav.conversationAnchors([message('u', 'user', '[查看文件](https://example.com) ![截图](x)')]);
  assert.equal(links[0].label, '查看文件 截图');
  const long = nav.conversationAnchors([message('u', 'user', '😀'.repeat(10000)), message('a', 'assistant', '🧪'.repeat(10000))])[0];
  assert.equal(Array.from(long.label).length, 32);
  assert.equal(Array.from(long.preview).length, 140);
  assert.ok(long.label.endsWith('…') && long.preview.endsWith('…'));
  assert.ok(long.label.isWellFormed() && long.preview.isWellFormed());
  const clipped = nav.conversationAnchors([message('u', 'user', ' '.repeat(8191) + '😀正文')])[0];
  assert.equal(clipped.label, zh('chat_new_message'));
  assert.ok(clipped.preview.isWellFormed());
});

test('touch mapping clamps both ends and remains finite for empty, fractional and invalid geometry', () => {
  assert.equal(nav.navigationIndexAt(0, 100, 5), 0);
  assert.equal(nav.navigationIndexAt(50, 100, 5), 2);
  assert.equal(nav.navigationIndexAt(100, 100, 5), 4);
  assert.equal(nav.navigationIndexAt(-20, 100, 5), 0);
  assert.equal(nav.navigationIndexAt(1000, 100, 5), 4);
  assert.equal(nav.navigationIndexAt(Infinity, 100, 5), 4);
  assert.equal(nav.navigationIndexAt(-Infinity, 100, 5), 0);
  assert.equal(nav.navigationIndexAt(NaN, 100, 5), 0);
  for (const height of [0, -1, NaN, Infinity]) assert.equal(nav.navigationIndexAt(50, height, 5), 0);
  for (const count of [0, -1, NaN, Infinity]) assert.equal(nav.navigationIndexAt(50, 100, count), -1);
  assert.equal(nav.navigationIndexAt(100, 100, 3.9), 2);
  assert.equal(nav.navigationIndexAt(50, 100, 1), 0);
});

test('visual slots stay bounded and consecutive independently of the selected turn', () => {
  assert.deepEqual(plain(nav.navigationTicks(0, 50)), []);
  assert.deepEqual(plain(nav.navigationTicks(NaN, 50)), []);
  assert.deepEqual(plain(nav.navigationTicks(1, 50)), [0]);
  assert.deepEqual(plain(nav.navigationTicks(2, 50)), [0, 1]);
  for (const count of [3, 4, 7, 101, 5000, 1000000000]) {
    for (const budget of [0, 1, 2, 3, 4, 17, 60, NaN, Infinity]) {
      assertSample(count, budget);
    }
  }
  assert.deepEqual(plain(nav.navigationTicks(5, 99)), [0, 1, 2, 3, 4]);
  assert.equal(nav.navigationTicks(5000, 40).length, 40);
});

test('viewport ranges preserve each visible turn when it fits and group only dense history', () => {
  assert.deepEqual(plain(nav.navigationTickRange(20, 20, 6, 8)), { start: 6, end: 8 });
  assert.deepEqual(plain(nav.navigationTickRange(20, 20, 6, 6)), { start: 6, end: 6 });
  assert.deepEqual(plain(nav.navigationTickRange(1000, 32, 500, 580)), { start: 16, end: 18 });
  assert.deepEqual(plain(nav.navigationTickRange(1000, 32, 998, 1200)), { start: 31, end: 31 });
  for (const args of [[0, 32, 0, 1], [20, 0, 0, 1], [20, 20, 0, -1], [20, 20, 5, 4],
    [20, 20, 20, 21], [20, 20, NaN, 10], [20, 20, 0, Infinity]]) {
    assert.deepEqual(plain(nav.navigationTickRange(...args)), { start: -1, end: -1 });
  }
});

test('thousands of turns keep stable identity and sampling while a reply grows', () => {
  const messages = [];
  for (let index = 0; index < 5000; index++) {
    messages.push(message('u' + index, 'user', '第 ' + index + ' 次检查'));
    messages.push(message('a' + index, 'assistant', '完成'));
  }
  const before = nav.conversationAnchors(messages);
  messages.at(-1).text = '持续输出内容'.repeat(100000);
  const after = nav.conversationAnchors(messages);
  assert.equal(after.length, 5000);
  assert.deepEqual(plain(after.map(anchor => [anchor.id, anchor.messageIndex])),
    plain(before.map(anchor => [anchor.id, anchor.messageIndex])));
  assertSample(after.length, 45);
  assert.ok(after.at(-1).preview.length <= 140);
});

test('an instance cache reuses unchanged summaries and rebuilds only changed messages, then prunes or clears them', () => {
  const cache = new nav.ConversationNavigationCache();
  const messages = [message('u1', 'user', '**第一轮**'), message('a1', 'assistant', '原始回答'),
    message('u2', 'user', '第二轮'), message('a2', 'assistant', '')];
  const before = nav.conversationAnchors(messages, cache);
  const firstUser = cache.get(messages[0]);
  const firstReply = cache.get(messages[1]);
  const secondUser = cache.get(messages[2]);
  const emptyReply = cache.get(messages[3]);
  assert.equal(cache.size, 4);
  assert.strictEqual(cache.get({ ...messages[0] }), firstUser);
  messages[3] = { ...messages[3], text: '流式回复增长' };
  const after = nav.conversationAnchors(messages, cache);
  assert.strictEqual(cache.get(messages[0]), firstUser);
  assert.strictEqual(cache.get(messages[1]), firstReply);
  assert.strictEqual(cache.get(messages[2]), secondUser);
  assert.notStrictEqual(cache.get(messages[3]), emptyReply);
  assert.equal(after[1].preview, '流式回复增长');
  assert.equal(before[1].preview, '第二轮');
  messages[0] = { ...messages[0], text: '同一消息修改标题' };
  assert.equal(nav.conversationAnchors(messages, cache)[0].label, '同一消息修改标题');
  assert.notStrictEqual(cache.get(messages[0]), firstUser);
  const blankUser = cache.get(message('role-change', 'user', ''));
  const blankAssistant = cache.get(message('role-change', 'assistant', ''));
  assert.notStrictEqual(blankUser, blankAssistant);
  assert.equal(blankUser.label, zh('chat_new_message')); assert.equal(blankAssistant.label, zh('chat_assistant_reply'));
  nav.conversationAnchors(messages.slice(0, 2), cache);
  assert.equal(cache.size, 2);
  cache.clear(); assert.equal(cache.size, 0);
  assert.notStrictEqual(cache.get(messages[1]), firstReply);
  nav.conversationAnchors([], cache); assert.equal(cache.size, 0);
  const other = new nav.ConversationNavigationCache();
  assert.notStrictEqual(other.get(messages[0]), cache.get(messages[0]));
});
