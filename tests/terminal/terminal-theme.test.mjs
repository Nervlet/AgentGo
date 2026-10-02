import assert from 'node:assert/strict';
import test from 'node:test';
import { readFileSync } from 'node:fs';
import { createWebTerminal } from '../helpers/web-terminal-harness.mjs';

const colors = mode => Object.fromEntries(JSON.parse(readFileSync(new URL(
  `../../entry/src/main/resources/${mode}/element/color.json`, import.meta.url), 'utf8')).color.map(item => [item.name, item.value]));
const base = colors('base');
const dark = { ...base, ...colors('dark') };

test('terminal native surfaces, preview and Web use the same palette under either App theme', async () => {
  const web = createWebTerminal();
  await web.whenReady;
  const theme = web.terminal.options.theme;
  for (const palette of [base, dark]) {
    assert.equal(palette.terminal_background, theme.background);
    assert.equal(palette.terminal_foreground, theme.foreground);
    assert.equal(palette.terminal_success, theme.green);
    assert.equal(palette.terminal_control_background, base.terminal_control_background);
    assert.equal(palette.terminal_secondary, base.terminal_secondary);
  }
  const css = readFileSync(new URL('../../packages/web-terminal/src/terminal.css', import.meta.url), 'utf8');
  assert.deepEqual([...css.matchAll(/--terminal-background:\s*(#[0-9a-f]+)/gi)].map(match => match[1]), [theme.background]);
  assert.match(css, /color-scheme:\s*dark;/, 'initial Web paint must not follow the system theme');
});

test('changing the system theme leaves terminal colors, output, input and viewport intact', async () => {
  for (const systemDark of [false, true]) {
    const web = createWebTerminal({ systemDark });
    await web.whenReady;
    const { api, terminal } = web;
    api.beginRestore(7);
    api.endRestore({ generation: 7, columns: 80, viewportY: 12, followOutput: false, anchor: 'line-12' });
    web.flush();
    api.write('saved output');
    const theme = { ...terminal.options.theme };
    assert.equal(theme.background, '#101114');
    const resizes = web.resizes.length;
    const resets = web.resetCount();
    web.setSystemDark(!systemDark);
    web.setSystemDark(systemDark);
    assert.deepEqual({ ...terminal.options.theme }, theme);
    assert.deepEqual(web.writes, ['saved output']);
    assert.equal(terminal.buffer.active.viewportY, 12);
    assert.equal(web.resizes.length, resizes);
    assert.equal(web.resetCount(), resets);
    assert.equal(web.openCount(), 1);
    terminal.input('still connected');
    assert.deepEqual(web.input, ['still connected']);
  }
});
