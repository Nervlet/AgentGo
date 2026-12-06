import test from 'node:test';
import assert from 'node:assert/strict';
import { loadEts } from '../helpers/ets-loader.mjs';

const { ArkWebPage } = loadEts('entry/src/main/ets/core/browser/ArkWebPage.ets', {}, { setTimeout, clearTimeout });
const dom = {
  title: ' Example ', children_nodes: [{ tag: 'html', visible: true, children_nodes: [
    { id: 'frame|doc|1', xpath: '/html[1]/body[1]/button[1]', tag: 'button', visible: true, clickable: true, children_nodes: [{ tag: '#text', text: ' Open ' }] },
    { id: 'frame|doc|2', tag: 'p', visible: true, text: 'hello\n world', attributes: { value: 'private' } },
    { tag: 'button', visible: false, clickable: true, id: 'hidden' },
    { tag: 'button', clickable: true, id: 'unknown-visibility' }
  ] }]
};
const plain = value => JSON.parse(JSON.stringify(value));

function fixture(response, timeout) {
  const commands = [];
  let available = true;
  const page = new ArkWebPage(async raw => {
    const command = JSON.parse(raw);
    commands.push(command);
    return response(command);
  }, () => available, undefined, timeout);
  return { page, commands, disable: () => { available = false; page.invalidate(); } };
}

test('exposes a bounded DOM projection and uses native IDs only internally', async () => {
  const { page, commands } = fixture(command => command.method === 'getFullDom' ? JSON.stringify(dom) : '');
  const first = await page.snapshot();
  const ref = first.nodes[0].ref;
  assert.match(ref, /^s\d{1,12}-1$/);
  assert.deepEqual(plain(first), { title: 'Example', nodes: [
    { ref, tag: 'button', label: 'Open', clickable: true },
    { ref: ref.replace(/-1$/, '-2'), tag: 'p', label: 'hello world', clickable: false }
  ] });
  await assert.rejects(page.click('frame|doc|1'), /expired/);
  await assert.rejects(page.click(first.nodes[1].ref), /cannot be clicked/);
  const second = await page.snapshot();
  await assert.rejects(page.click(first.nodes[0].ref), /expired/);
  await page.click(second.nodes[0].ref);
  await assert.rejects(page.click(second.nodes[0].ref), /expired/);
  assert.deepEqual(commands.map(command => command.method), ['getFullDom', 'getFullDom', 'getFullDom', 'click']);
  assert.deepEqual(commands.at(-1).params, { nodeid: 'frame|doc|1', 'XPath/nodeid': '/html[1]/body[1]/button[1]' });
});

test('a new ArkWeb instance cannot accept references from a released tab', async () => {
  const original = fixture(() => JSON.stringify(dom));
  const ref = (await original.page.snapshot()).nodes[0].ref;
  const replacement = fixture(() => JSON.stringify(dom));
  assert.notEqual((await replacement.page.snapshot()).nodes[0].ref, ref);
  await assert.rejects(replacement.page.click(ref), /expired/);
  assert.deepEqual(replacement.commands.map(command => command.method), ['getFullDom']);
});

test('a different element at the same XPath is never clicked', async () => {
  const moved = plain(dom);
  moved.children_nodes[0].children_nodes[0].id = 'frame|doc|3';
  let seen = 0;
  const { page, commands } = fixture(() => JSON.stringify(seen++ === 0 ? dom : moved));
  const target = (await page.snapshot()).nodes[0].ref;
  await assert.rejects(page.click(target), /target changed/);
  assert.deepEqual(commands.map(command => command.method), ['getFullDom', 'getFullDom']);
});

test('switching away before a native click prevents the mutation', async () => {
  const { page, commands } = fixture(() => JSON.stringify(dom));
  const target = (await page.snapshot()).nodes[0].ref;
  await assert.rejects(page.click(target, () => false), /browser session ended/);
  assert.deepEqual(commands.map(command => command.method), ['getFullDom', 'getFullDom']);
});

test('navigation and revocation discard references and pending native results', async () => {
  const { page, disable, commands } = fixture(() => JSON.stringify(dom));
  const snapshot = await page.snapshot();
  page.invalidate();
  await assert.rejects(page.click(snapshot.nodes[0].ref), /expired/);
  disable();
  await assert.rejects(page.snapshot(), /not available/);
  assert.equal(commands.length, 1);
  let finish;
  const inflight = fixture(() => new Promise(resolve => { finish = resolve; }));
  const snapshotPending = inflight.page.snapshot();
  const rejected = assert.rejects(snapshotPending, /changed/);
  inflight.page.invalidate();
  await assert.rejects(inflight.page.snapshot(), /busy/);
  finish(JSON.stringify(dom));
  await rejected;
});

test('a hanging capture returns an error and does not stall a fresh page snapshot', async () => {
  let release;
  const hung = new Promise(resolve => { release = resolve; });
  const { page, commands } = fixture(command => command.method === 'screenCapture' ? hung : JSON.stringify(dom), 12);
  await assert.rejects(page.screenshot(), /did not finish/);
  assert.equal((await page.snapshot()).title, 'Example');
  await assert.rejects(page.screenshot(), /earlier ArkWeb command/);
  assert.deepEqual(commands.map(command => command.method), ['screenCapture', 'getFullDom']);
  release('iVBORw0KGgo=');
});

test('a timed out click is never dispatched again while its native result is unknown', async () => {
  const { page, commands } = fixture(command => command.method === 'click' ? new Promise(() => {}) : JSON.stringify(dom), 12);
  const ref = (await page.snapshot()).nodes[0].ref;
  await assert.rejects(page.click(ref), /did not finish/);
  page.navigationStarted();
  const updated = (await page.snapshot()).nodes[0].ref;
  await assert.rejects(page.click(updated), /earlier ArkWeb command/);
  assert.equal(commands.filter(command => command.method === 'click').length, 1);
});

test('fails closed for oversized or invalid native responses', async () => {
  const nodes = Array.from({ length: 150 }, (_, i) => ({ id: `a-${i}`, tag: 'p', visible: true, text: 'x'.repeat(300) }));
  const page = fixture(() => JSON.stringify({ title: 'sample', children_nodes: nodes })).page;
  const snapshot = await page.snapshot();
  assert.equal(snapshot.nodes.length, 100);
  assert.equal(snapshot.nodes[0].label.length, 240);
  await assert.rejects(fixture(() => 'x'.repeat(600_000)).page.snapshot(), /limit/);
  await assert.rejects(fixture(() => '{"code":132}').page.snapshot(), /snapshot/);
  const captured = 'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+jhJ0AAAAASUVORK5CYII=';
  assert.equal(await fixture(() => captured).page.screenshot(), captured);
  assert.equal(await fixture(() => JSON.stringify({ code: 10, data: captured })).page.screenshot(), captured);
  await assert.rejects(fixture(() => JSON.stringify({ code: 132, data: captured })).page.screenshot(), /unavailable/);
  await assert.rejects(fixture(() => '{"code":132}').page.screenshot(), /unavailable/);
  await assert.rejects(fixture(() => 'iVBORw0KGgo' + 'A'.repeat(1024 * 1024)).page.screenshot(), /limit/);
  const failedClick = fixture(command => command.method === 'getFullDom' ? JSON.stringify(dom) : '{"code":352}').page;
  const target = (await failedClick.snapshot()).nodes[0].ref;
  await assert.rejects(failedClick.click(target), /ArkWeb status 352/);
  await assert.rejects(failedClick.click(target), /expired/);
});
