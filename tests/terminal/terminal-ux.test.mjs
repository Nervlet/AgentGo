import assert from 'node:assert/strict';
import test from 'node:test';
import { readFileSync } from 'node:fs';
import { compileArkUIController } from '../helpers/arkui-controller.mjs';
import { loadEts, runEts } from '../helpers/ets-loader.mjs';
import { createWebTerminal } from '../helpers/web-terminal-harness.mjs';

const { TerminalViewStateStore: views } = loadEts('entry/src/main/ets/features/terminal/service/TerminalViewStateStore.ets');
const sample = (generation = 3) => ({ generation, columns: 80, viewportY: 12, baseY: 40, followOutput: false, anchor: 'saved line' });

test('terminal view state is isolated by id and connection generation', () => {
  views.clear(); views.save('one', sample()); views.save('two', { ...sample(), viewportY: 30 });
  assert.equal(views.get('one', 3).viewportY, 12);
  assert.equal(views.get('two', 3).viewportY, 30);
  assert.equal(views.get('one', 4), undefined);
  const copy = views.get('one', 3); copy.viewportY = 0;
  assert.equal(views.get('one', 3).viewportY, 12);
  views.remove('one'); assert.equal(views.get('one', 3), undefined);
});

test('terminal viewport input is bounded and rejects malformed or stale bridge messages', () => {
  views.clear();
  views.saveJson('one', 3, JSON.stringify(sample(2)));
  views.saveJson('one', 3, 'not-json');
  views.saveJson('one', 3, 'null');
  views.save('one', { ...sample(), viewportY: -1 });
  assert.equal(views.get('one', 3), undefined);
  views.save('one', { ...sample(), anchor: 'a'.repeat(1000) });
  assert.equal(views.get('one', 3).anchor.length, 256);
  for (let index = 0; index < 65; index++) views.save('item-' + index, sample());
  assert.equal(views.get('item-0', 3), undefined);
  assert.equal(views.get('item-64', 3).viewportY, 12);
});

let opened = [];
let copied = [];
let clipboardFails = false;
const links = loadEts('entry/src/main/ets/features/terminal/service/TerminalLinkService.ets', {
  '@kit.AbilityKit': {}, '@kit.ArkTS': { url: { URL } },
  '@kit.BasicServicesKit': { pasteboard: {
    MIMETYPE_TEXT_PLAIN: 'text/plain', createData: (type, value) => ({ type, value }),
    getSystemPasteboard: () => ({ setData: async data => { if (clipboardFails) throw Error('denied'); copied.push(data); } })
  } }
});

test('terminal links only open valid explicit HTTP(S) URLs and copy the same target', async () => {
  opened = []; copied = [];
  const context = { openLink: async value => { opened.push(value); } };
  await links.openTerminalLink(context, 'https://example.com/a?q=hello#part');
  await links.copyTerminalLink('https://example.com/a?q=hello#part');
  assert.deepEqual(opened, ['https://example.com/a?q=hello#part']);
  assert.deepEqual(copied, [{ type: 'text/plain', value: opened[0] }]);
  for (const invalid of ['javascript:alert(1)', 'file:///etc/passwd', 'ssh://host', 'https://',
    'https://example.com/\nrun', 'https://user:secret@example.com', ' https://example.com', 'https://' + 'a'.repeat(8200)]) {
    assert.equal(links.validateTerminalLink(invalid), undefined);
    await assert.rejects(links.openTerminalLink(context, invalid), /HTTP/);
  }
  assert.equal(opened.length, 1);
});

test('terminal link failures produce actionable UI error messages', async () => {
  await assert.rejects(links.openTerminalLink({ openLink: async () => { throw Error('no handler'); } }, 'https://example.com'), /复制/);
  clipboardFails = true;
  await assert.rejects(links.copyTerminalLink('https://example.com'), /复制失败/);
  clipboardFails = false;
});

async function webTerminal(options = {}) {
  const web = createWebTerminal(options);
  await web.whenReady;
  return web;
}

test('viewport restoration waits for replay parsing, finds shifted lines, and preserves position on fit', async () => {
  const { terminal, api, reports, flush, fit } = await webTerminal();
  terminal.lines.set(45, 'saved line');
  api.beginRestore(3);
  api.endRestore({ ...sample(), viewportY: 12 });
  assert.equal(terminal.buffer.active.viewportY, 100);
  assert.equal(reports.length, 0);
  flush(); assert.equal(terminal.buffer.active.viewportY, 45);
  assert.equal(reports.at(-1).followOutput, false);
  fit(); assert.equal(terminal.buffer.active.viewportY, 45);
});

test('keyboard-sized fits preserve reading position, input focus and pending modifiers without resetting the terminal', async () => {
  for (const [keys, expected] of [[['Ctrl'], '\x03'], [['Alt'], '\x1bc'], [['Ctrl', 'Alt'], '\x1b\x03']]) {
    const web = await webTerminal(), { terminal, api, flush, fit } = web;
    api.beginRestore(3); api.endRestore({ ...sample(), anchor: 'line-12' }); flush();
    api.focus(); keys.forEach(key => api.pressKey(key));
    for (const rows of [10, 24]) {
      web.setFit(current => { current.rows = rows; }); fit();
      assert.equal(terminal.buffer.active.viewportY, 12);
      assert.equal(terminal.focusCount, 1);
      if (keys.includes('Ctrl')) assert.equal(web.modifiers.at(-1), true);
      if (keys.includes('Alt')) assert.equal(web.altModifiers.at(-1), true);
      assert.equal(web.openCount(), 1); assert.equal(web.resetCount(), 0);
    }
    assert.deepEqual(web.resizes, [[80, 24], [80, 10], [80, 24]]);
    terminal.input('c'); assert.deepEqual(web.input, [expected]);
    assert.equal(web.modifiers.at(-1), false); assert.equal(web.altModifiers.at(-1), false);
  }
});

test('bottom-following sessions stay at bottom and reconnect invalidates pending restoration', async () => {
  const { terminal, api, flush, reports } = await webTerminal();
  api.beginRestore(3); api.endRestore({ ...sample(), followOutput: true }); flush();
  assert.equal(terminal.buffer.active.viewportY, 100);
  assert.equal(reports.at(-1).followOutput, true);
  api.beginRestore(3); api.endRestore(sample());
  api.reset(4); flush();
  assert.equal(terminal.buffer.active.viewportY, 0);
  assert.equal(reports.at(-1).generation, 4);
});

test('read-only terminal history disables terminal input without discarding the viewport', async () => {
  const { terminal, api, flush } = await webTerminal();
  api.beginRestore(3); api.endRestore({ ...sample(), anchor: 'line-12' }); flush();
  api.setReadOnly(true);
  assert.equal(terminal.options.disableStdin, true);
  assert.equal(terminal.options.cursorBlink, false);
  assert.equal(terminal.buffer.active.viewportY, 12);
  api.setReadOnly(false); assert.equal(terminal.options.disableStdin, false);
});


test('independent terminal theme is applied at construction and the first frame waits for history replay', async () => {
  const { terminal, api, rendered, flush } = await webTerminal();
  assert.equal(terminal.options.theme.background, '#101114');
  assert.equal(rendered.length, 0);
  api.beginRestore(3); api.endRestore(sample());
  assert.equal(rendered.length, 0);
  flush(); assert.deepEqual(rendered, [3]);
  api.beginRestore(3); api.endRestore(sample()); api.reset(4); flush();
  assert.deepEqual(rendered, [3]);
});

test('hidden terminal cannot send input or resize the SSH PTY, and showing it preserves scroll position', async () => {
  const { terminal, api, input, resizes, fit, flush } = await webTerminal();
  api.beginRestore(3); api.endRestore({ ...sample(), anchor: 'line-12' }); flush();
  api.setActive(false);
  assert.equal(terminal.blurred, true);
  terminal.input('hidden keystroke');
  terminal.cols = 50; fit();
  assert.deepEqual(input, []); assert.equal(resizes.length, 1);
  api.setActive(true);
  assert.equal(terminal.buffer.active.viewportY, 12);
  assert.equal(resizes.length, 2);
  terminal.input('visible keystroke'); assert.deepEqual(input, ['visible keystroke']);
});


test('first reveal resends unchanged geometry when the native hidden pane discarded its startup resize', async () => {
  const { api, terminal, resizes, nativeResizes, setNativeVisible, flush } = await webTerminal({ initiallyVisible: false, columns: 112, rows: 37 });
  assert.deepEqual(resizes, [[112, 37]]);
  assert.deepEqual(nativeResizes, [], 'native ignores startup resize while its pane is hidden');
  api.beginRestore(3); api.endRestore({ ...sample(), columns: 112, anchor: 'line-12' }); flush();
  setNativeVisible(true); api.setActive(true);
  assert.deepEqual(nativeResizes, [[112, 37]], 'activation must correct the default remote PTY geometry even without a layout change');
  assert.equal(terminal.buffer.active.viewportY, 12);
  api.setActive(true);
  assert.equal(nativeResizes.length, 1, 'repeated active state does not send redundant resize requests');
});

test('terminal focus acknowledges the real input element and refuses hidden or read-only terminals', async () => {
  const web=await webTerminal();
  assert.equal(web.api.focus(),true);assert.equal(web.terminal.focusCount,1);
  web.api.setActive(false);assert.equal(web.api.focus(),false);assert.equal(web.terminal.focusCount,1);
  web.api.setActive(true);web.api.setReadOnly(true);assert.equal(web.api.focus(),false);
  web.api.setReadOnly(false);assert.equal(web.api.focus(),true);assert.equal(web.terminal.focusCount,2);
});

test('terminal progress only replaces unattended SSH transitions; prompts and errors remain interactive', () => {
  const code = readFileSync(new URL('../../entry/src/main/ets/features/connections/components/SshConnectionPane.ets', import.meta.url), 'utf8');
  const exported = {};
  runEts(compileArkUIController(code, 'SshConnectionPane'), { exports: exported, require: () => ({}) });
  const view = new exported.SshConnectionPane();
  view.host = { authentication: 'password' };
  view.state = { phase: 'connecting' };
  assert.equal(view.inlineProgress(), false);
  view.terminalSurface = true;
  assert.equal(view.inlineProgress(), true);
  for (const phase of ['idle', 'failed', 'error', 'closed', 'verify', 'auth']) {
    view.state = { phase };
    assert.equal(view.inlineProgress(), false, phase);
  }
  view.state = { phase: 'verify', requiresInteraction: false };
  assert.equal(view.inlineProgress(), true);
  view.state = { phase: 'auth' };
  view.credentialBusy = true;
  assert.equal(view.inlineProgress(), true);
  view.credentialBusy = false;
  view.state = { phase: 'authenticating' };
  assert.equal(view.inlineProgress(), true);
  view.secret = 'test';
  assert.equal(view.inlineProgress(), false);
});

test('per-terminal keyboard zoom is discarded on removal and on workspace reset', () => {
  views.setFontSize('one', 12);
  views.setFontSize('two', 18);
  views.remove('one');
  assert.equal(views.fontSize('one', 14), 14);
  assert.equal(views.fontSize('two', 14), 18);
  views.clear();
  assert.equal(views.fontSize('two', 14), 14);
});
