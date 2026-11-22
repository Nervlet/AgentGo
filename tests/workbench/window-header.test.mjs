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

test('desktop and hidden-rail floating action bars opt in without changing inline terminal headers or the ports add action', () => {
  const workspace = readFileSync(new URL('../../entry/src/main/ets/features/workbench/components/ToolWorkspacePane.ets', import.meta.url), 'utf8');
  assert.equal(workspace.match(/WindowHeader\(\{ contentAlign: FlexAlign.End, hitTestMode: HitTestMode.Transparent \}\)/g)?.length, 2);
  assert.match(workspace, /private terminalSessionBar\(\)[\s\S]*?WindowHeader\(\{ separatorWidth: 1 \}\)/);
  const ports = readFileSync(new URL('../../entry/src/main/ets/features/workspace/components/PortForwardingPane.ets', import.meta.url), 'utf8');
  assert.match(ports, /buttonId: 'ports-add',[\s\S]*?available: !this.host.removed, onAction: \(\): void => this.edit\(\)/);
});
