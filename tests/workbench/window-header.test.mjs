import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { compileArkUIController } from '../helpers/arkui-controller.mjs';
import { compileEts, runEts } from '../helpers/ets-loader.mjs';

const source = readFileSync(new URL('../../entry/src/main/ets/shared/components/WindowHeader.ets', import.meta.url), 'utf8');
const modes = { Default: 0, Block: 1, Transparent: 2, None: 3 };
const globals = { HitTestMode: modes, FlexAlign: { Start: 'start', End: 'end' }, Color: { Transparent: 'transparent' } };
const logic = compileArkUIController(source, 'WindowHeader');
// Evaluate the actual small builder's branches and native modifiers, not a synthetic hit-test engine.
// Mouse/touch dispatch and desktop chrome still require verification on a real device.
const body = source.match(/  build\(\) \{\n([\s\S]*?)\n  \}\n\}/)[1]
  .replaceAll('Row() { this.content() }', 'Row().content(this.content)');
const renderer = compileEts('export function render() {\n' + body + '\n}', 'WindowHeader.render.ts');
function fixture({ desktop = true, separator = 0, mode } = {}) {
  const exported = {}, rendered = {}, rows = []; let contentCalls = 0;
  runEts(logic, { ...globals, exports: exported });
  const header = new exported.WindowHeader();
  header.chrome = { enabled: desktop, windowWidth: 1000, right: 0, top: 0, width: 120, height: 44 };
  header.separatorWidth = separator;
  if (mode !== undefined) header.hitTestMode = mode;
  header.content = () => { contentCalls++; };
  runEts(renderer, { ...globals, exports: rendered, Row() {
    const properties = {}; rows.push(properties);
    const row = new Proxy({}, { get(_target, name) { return (...values) => {
      if (name === 'content') values[0](); else properties[name] = values;
      return row;
    }; } });
    return row;
  } });
  return { header, rows, render: () => rendered.render.call(header), contentCalls: () => contentCalls };
}

test('compact workbench icons share a 36 vp pitch inside independent 44 vp targets', () => {
  const icon = readFileSync(new URL('../../entry/src/main/ets/shared/components/IconButton.ets', import.meta.url), 'utf8');
  const exported = {};
  runEts(compileArkUIController(icon, 'IconButton'), { exports: exported, require: () => ({}) });
  const button = new exported.IconButton();
  assert.equal(button.faceSize(), 32);
  assert.equal(button.faceOffset(), 0);
  for (const count of [1, 2, 3]) {
    button.groupSize = count;
    let previous;
    for (let index = 0; index < count; index++) {
      button.groupIndex = index;
      const center = 22 + button.faceOffset();
      assert.equal(button.faceSize(), 28);
      assert.ok(center >= button.faceSize() / 2 && center + button.faceSize() / 2 <= 44);
      if (index > 0) assert.equal(index * 44 + center - previous, 36);
      previous = index * 44 + center;
    }
  }
  assert.match(icon, /width\(ComponentMetrics.touchSize\)\.height\(ComponentMetrics.touchSize\)/);
});

test('ordinary desktop headers retain default hit testing', () => {
  const h = fixture(); h.render();
  assert.equal(h.header.hitTestMode, modes.Default);
  assert.equal(h.rows[0].hitTestBehavior[0], modes.Default); assert.equal(h.contentCalls(), 1);
});

test('floating desktop headers forward blank-area hits without suppressing their action content or native insets', () => {
  const h = fixture({ mode: modes.Transparent });
  h.header.measure({ globalPosition: { x: 0, y: 0 }, width: 1000, height: 44 });
  h.render();
  assert.equal(h.rows[0].hitTestBehavior[0], modes.Transparent);
  assert.equal(h.contentCalls(), 1); assert.equal(h.rows[0].padding[0].right, h.header.inset);
  assert.ok(h.header.inset >= 120); assert.ok(h.rows[0].constraintSize[0].minHeight > 0);
});

test('separator headers honor the selected hit mode on narrow layouts, while content-only headers keep their structure', () => {
  const separated = fixture({ desktop: false, separator: 1, mode: modes.Transparent }); separated.render();
  assert.equal(separated.rows[0].hitTestBehavior[0], modes.Transparent); assert.equal(separated.contentCalls(), 1);
  const plain = fixture({ desktop: false, mode: modes.Transparent }); plain.render();
  assert.equal(plain.rows.length, 0); assert.equal(plain.contentCalls(), 1);
});

test('the add button follows short tab strips while overflowing tabs leave room for every visible action', () => {
  const workspace = readFileSync(new URL('../../entry/src/main/ets/features/workbench/components/ToolWorkspacePane.ets', import.meta.url), 'utf8');
  const exported = {};
  runEts(compileArkUIController(workspace, 'ToolWorkspacePane'), { exports: exported, require: () => ({}) });
  const pane = Object.create(exported.ToolWorkspacePane.prototype);
  const tabs = [{ id: 'one', kind: 'terminal' }, { id: 'two', kind: 'tree' }];
  pane.visibleTabs = () => tabs;
  pane.selectedId = () => 'one';
  pane.headerWidth = 550;
  assert.equal(pane.tabStripWidth(), pane.tabWidth(tabs[0]) + 4 + pane.tabWidth(tabs[1]));
  tabs.push(...Array.from({ length: 12 }, (_, index) => ({ id: String(index), kind: 'terminal' })));
  for (const width of [152, 180, 223, 224, 259, 360, 550]) {
    pane.headerWidth = width;
    const controls = width < 224 ? 2 : 3;
    assert.equal(pane.tabStripWidth() + 4 + controls * 44, width);
    assert.ok(pane.tabStripWidth() >= pane.tabWidth(tabs[0]));
  }
  pane.showDockToggle = true;
  for (const width of [196, 223, 244, 267, 268, 360, 550]) {
    pane.headerWidth = width;
    const controls = width < 268 ? 3 : 4;
    assert.equal(pane.tabStripWidth() + 4 + controls * 44, width);
    assert.ok(pane.tabStripWidth() >= pane.tabWidth(tabs[0]));
  }
  tabs.length = 0;
  assert.equal(pane.tabStripWidth(), 0);
});

test('one inline tool strip reserves window controls for every tool and keeps the ports action', () => {
  const workspace = readFileSync(new URL('../../entry/src/main/ets/features/workbench/components/ToolWorkspacePane.ets', import.meta.url), 'utf8');
  assert.match(workspace, /private toolTabs\(\)[\s\S]*?WindowHeader\(\{ separatorWidth: this\.showingPicker\(\) \? 0 : 1,[\s\S]*?buttonId: 'workspace-add-tool'/);
  assert.match(workspace, /if \(this\.showingPicker\(\)\) this\.surfacePicker\(\)/);
  assert.doesNotMatch(workspace, /\.bindMenu\(|WorkbenchToolsMenu/);
  assert.equal(workspace.match(/this\.toolTabs\(\)/g)?.length, 1);
  assert.doesNotMatch(workspace, /terminalSessionBar|desktopToolActions/);
  assert.match(workspace, /buttonId: 'tool-close-'[\s\S]*?this\.onDismissTab\(tab.id, false\)/);
  const ports = readFileSync(new URL('../../entry/src/main/ets/features/workspace/components/PortForwardingPane.ets', import.meta.url), 'utf8');
  assert.match(ports, /buttonId: 'ports-add',[\s\S]*?available: !this.host.removed, onAction: \(\): void => this.edit\(\)/);
});
