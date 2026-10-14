import { compileArkUIController } from '../helpers/arkui-controller.mjs';
import assert from 'node:assert/strict';
import { test } from 'node:test';
import { readFileSync } from 'node:fs';
import { runEts } from '../helpers/ets-loader.mjs';
import { frameModel } from '../helpers/conversation-list-model.mjs';

const source = readFileSync(new URL('../../entry/src/main/ets/features/workbench/components/WorkbenchSplitter.ets', import.meta.url), 'utf8');
const compiled = compileArkUIController(source, 'WorkbenchSplitter');
function harness() {
  const exports = {}, frames = [], moves = [], endings = [];
  let cancelled = 0;
  runEts(compiled, { exports, require(name) {
    assert.equal(name, '../../../shared/model/FrameUpdate'); return frameModel;
  } });
  const splitter = new exports.WorkbenchSplitter();
  splitter.getUIContext = () => ({ postFrameCallback: frame => frames.push(frame) });
  splitter.onResize = offset => moves.push(offset);
  splitter.onResizeEnd = offset => endings.push(offset);
  splitter.onResizeCancel = () => cancelled++;
  return { splitter, frames, moves, endings, cancellations: () => cancelled };
}

test('real-time splitter applies the most recent finger position each frame before release', () => {
  const h = harness(); h.splitter.startDrag();
  for (let i = 0; i < 100; i++) h.splitter.updateDrag(i);
  assert.equal(h.frames.length, 1); h.frames.shift().onFrame(0);
  assert.deepEqual(h.moves, [99]); assert.deepEqual(h.endings, []);
  h.splitter.updateDrag(120); h.frames.shift().onFrame(0);
  assert.deepEqual(h.moves, [99, 120]);
  h.splitter.updateDrag(130); const pending = h.frames.shift(); h.splitter.endDrag(140); pending.onFrame(0);
  assert.deepEqual(h.moves, [99, 120]); assert.deepEqual(h.endings, [140]);
});

test('cancel, disappearance and disabled dragging cannot apply a queued width change', () => {
  for (const finish of ['cancelDrag', 'aboutToDisappear']) {
    const h = harness(); h.splitter.startDrag(); h.splitter.updateDrag(80);
    h.splitter[finish](); h.frames.shift().onFrame(0); h.splitter.endDrag(90);
    assert.deepEqual(h.moves, []); assert.deepEqual(h.endings, []); assert.equal(h.cancellations(), 1);
  }
  const h = harness(); h.splitter.resizeEnabled = false; h.splitter.startDrag(); h.splitter.updateDrag(100);
  assert.equal(h.frames.length, 0);
});
