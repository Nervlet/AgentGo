import assert from 'node:assert/strict';
import { test } from 'node:test';
import { readFileSync } from 'node:fs';
import { loadEts, runEts } from '../helpers/ets-loader.mjs';
import { compileArkUIController } from '../helpers/arkui-controller.mjs';
import { KeyCode, KeyType, keyEvent } from '../helpers/key-events.mjs';

const model = loadEts('entry/src/main/ets/shared/model/ImageViewport.ets');
const { emptyImageViewport, imageDisplaySize, resizeImageViewport, zoomImageViewport, panImageViewport, fitImageViewport } = model;
const plain = value => JSON.parse(JSON.stringify(value));
const fitted = (width = 1000, height = 600, imageWidth = 2000, imageHeight = 1000) =>
  resizeImageViewport(emptyImageViewport(), width, height, imageWidth, imageHeight);
const closeTo = (actual, expected) => assert.ok(Math.abs(actual - expected) < 1e-7, `${actual} != ${expected}`);

// Test transforms separately from rendering, including the source and layout callback order on native Image.
test('fit contains wide screenshots and tall images without distortion, regardless of callback order', () => {
  assert.deepEqual(plain(imageDisplaySize(fitted())), { width: 1000, height: 500 });
  assert.deepEqual(plain(imageDisplaySize(fitted(320, 600, 1000, 3000))), { width: 200, height: 600 });
  let view = resizeImageViewport(emptyImageViewport(), 320, 600);
  assert.equal(view.width, 320);
  view = resizeImageViewport(view, view.width, view.height, 1000, 3000);
  assert.equal(imageDisplaySize(view).height, 600);
  view = resizeImageViewport(emptyImageViewport(), 0, 0, 2000, 1000);
  view = resizeImageViewport(view, 1000, 600);
  assert.equal(imageDisplaySize(view).width, 1000);
});

test('zoom holds the pointer image point stationary and a moving pinch center also translates', () => {
  const view = fitted();
  const zoomed = zoomImageViewport(view, 2, 700, 350);
  assert.equal(zoomed.scale, 2); assert.equal(zoomed.x, -200); assert.equal(zoomed.y, -50);
  const moved = zoomImageViewport(view, 2, 700, 350, 740, 390);
  assert.equal(moved.x, -160); assert.equal(moved.y, -10);
  assert.equal(view.scale, 1); assert.equal(view.x, 0);
});

test('zoom and pan clamp to the image edges and zooming back to fit centers both axes', () => {
  const view = panImageViewport(zoomImageViewport(fitted(), 2), 9999, -9999);
  assert.equal(view.x, 500); assert.equal(view.y, -200);
  assert.equal(zoomImageViewport(view, 999).scale, 8);
  const reset = zoomImageViewport(view, 0.1, 900, 500);
  assert.equal(reset.scale, 1); assert.equal(reset.x, 0); assert.equal(reset.y, 0);
  const tall = panImageViewport(zoomImageViewport(fitted(320, 600, 100, 2000), 2), 300, 500);
  assert.equal(tall.x, 0); assert.equal(tall.y, 300);
  assert.deepEqual(plain(fitImageViewport(view)), plain(fitted()));
});

test('folding and window reflow preserve zoom and the centered image point, bounded at new edges', () => {
  const before = panImageViewport(zoomImageViewport(fitted(), 3), -200, 100);
  const resized = resizeImageViewport(before, 500, 800);
  assert.equal(resized.scale, 3); assert.equal(resized.x, -100); assert.equal(resized.y, 0);
  closeTo(resized.x / (imageDisplaySize(resized).width * resized.scale),
    before.x / (imageDisplaySize(before).width * before.scale));
  assert.equal(resizeImageViewport(resized, 0, 0), resized, 'transient zero-size fold frames do not discard the view');
  const restored = resizeImageViewport(resized, 1000, 600);
  assert.equal(restored.x, -200); assert.equal(restored.scale, 3);
});

test('replacing a thumbnail with the full-resolution source retains transforms; invalid input is inert', () => {
  const before = panImageViewport(zoomImageViewport(fitted(1000, 600, 200, 100), 2), 150, -100);
  assert.deepEqual(plain(resizeImageViewport(before, 1000, 600, 4000, 2000)), { ...plain(before), imageWidth: 4000, imageHeight: 2000 });
  for (const bad of [NaN, Infinity, -1]) {
    assert.equal(resizeImageViewport(before, bad, 600), before);
    assert.equal(resizeImageViewport(before, 1000, 600, bad, 100), before);
    assert.equal(zoomImageViewport(before, bad), before);
  }
  assert.equal(zoomImageViewport(before, 2, NaN, 0), before);
  assert.equal(panImageViewport(before, Infinity, 0), before);
});

const K = { ...KeyCode, KEYCODE_PLUS: 2066, KEYCODE_EQUALS: 2058, KEYCODE_MINUS: 2057, KEYCODE_0: 2000,
  KEYCODE_NUMPAD_0: 2103, KEYCODE_NUMPAD_SUBTRACT: 2115, KEYCODE_NUMPAD_ADD: 2116,
  KEYCODE_DPAD_LEFT: 2014, KEYCODE_DPAD_RIGHT: 2015 };
const AxisAction = { BEGIN: 1, UPDATE: 2, END: 3, CANCEL: 4 };
const source = readFileSync(new URL('../../entry/src/main/ets/shared/components/ImageViewer.ets', import.meta.url), 'utf8');
const compiled = compileArkUIController(source, 'ImageViewer');
function harness(api = 26) {
  const storage = new Map(); const module = { exports: {} };
  const native = { '@kit.BasicServicesKit': { deviceInfo: { sdkApiVersion: api } }, '@kit.InputKit': { KeyCode: K }, '../model/ImageViewport': model };
  runEts(compiled, { exports: module.exports, KeyType, AxisAction,
    AppStorage: { setOrCreate: (key, value) => storage.set(key, value) },
    __nativeDependencies: native });
  const page = new module.exports.ImageViewer();
  page.source = 'data:image/png;base64,fixture'; page.aboutToAppear(); page.measure(1000, 600); page.loaded(2000, 1000);
  return { page, storage };
}

test('viewer scopes App zoom suppression to its lifetime and retry revives an identical failed source', () => {
  const { page, storage } = harness();
  assert.equal(storage.get('imagePreviewActive'), true);
  let retries = 0; page.onRetry = () => retries++;
  page.failed = true; assert.equal(page.ready(), false);
  page.retry(); assert.equal(page.failed, false); assert.equal(page.decoding, true); assert.equal(retries, 1);
  page.startPan(); page.aboutToDisappear();
  assert.equal(storage.get('imagePreviewActive'), false); assert.equal(page.panning, false);
});

test('pinch takes ownership from pan without a stale pan offset jump, and cancel ends the gesture', () => {
  const { page } = harness(); page.startPan();
  page.startPinch({ pinchCenterX: 600, pinchCenterY: 300 });
  page.updatePinch({ scale: 2, pinchCenterX: 600, pinchCenterY: 300 });
  assert.equal(page.view.scale, 2); assert.equal(page.view.x, -100);
  page.updatePan({ offsetX: 900, offsetY: 900 }); assert.equal(page.view.x, -100);
  page.endGestures(); const view = page.view;
  page.updatePinch({ scale: 7, pinchCenterX: 900, pinchCenterY: 600 }); assert.equal(page.view, view);
  page.startPan(); page.updatePan({ offsetX: 200, offsetY: 0 }); assert.equal(page.view.x, 100);
});

test('double tap, buttons and keyboard operate only on image scale; Esc closes without resetting the view', () => {
  const { page } = harness(); const tap = { fingerList: [{ localX: 700, localY: 300 }] };
  page.doubleTap(tap); assert.equal(page.view.scale, 2); assert.equal(page.view.x, -200);
  page.doubleTap(tap); assert.equal(page.view.scale, 1); assert.equal(page.view.x, 0);
  assert.equal(page.handleKey(keyEvent(K.KEYCODE_EQUALS, ['Ctrl'])), true); assert.equal(page.view.scale, 1.25);
  page.handleKey(keyEvent(K.KEYCODE_EQUALS, ['Ctrl'], KeyType.Up)); assert.equal(page.view.scale, 1.25);
  page.handleKey(keyEvent(K.KEYCODE_NUMPAD_ADD)); assert.equal(page.view.scale, 1.5625);
  page.handleKey(keyEvent(K.KEYCODE_DPAD_RIGHT)); assert.equal(page.view.x, -44);
  page.handleKey(keyEvent(K.KEYCODE_NUMPAD_0)); assert.equal(page.view.scale, 1); assert.equal(page.view.x, 0);
  assert.equal(page.handleKey(keyEvent(K.KEYCODE_EQUALS, ['Alt'])), false);
  assert.equal(page.handleKey(keyEvent(K.KEYCODE_N, ['Ctrl'])), false);
  let closed = 0; page.onClose = () => closed++;
  assert.equal(page.handleKey(keyEvent(K.KEYCODE_ESCAPE)), true); assert.equal(closed, 1);
  page.handleKey(keyEvent(K.KEYCODE_ESCAPE, [], KeyType.Up)); assert.equal(closed, 1);
});

test('mouse wheel zooms around the cursor; touchpad pinch is absolute and ends cleanly', () => {
  const { page } = harness();
  const axis = (scale, action = AxisAction.UPDATE, delta = 0) => ({ action, x: 600, y: 300,
    getPinchAxisScaleValue: () => scale, getVerticalAxisValue: () => delta });
  page.axis(axis(0, AxisAction.BEGIN, -120)); const wheel = page.view;
  assert.ok(wheel.scale > 1); closeTo(wheel.x, -(wheel.scale - 1) * 100);
  page.fit();
  page.axis(axis(1, AxisAction.BEGIN)); page.axis(axis(2)); page.axis(axis(3));
  assert.equal(page.view.scale, 3); assert.equal(page.view.x, -200);
  page.axis(axis(0, AxisAction.END)); assert.equal(page.axisPinching, false);
  const older = harness(17).page;
  older.axis({ action: AxisAction.UPDATE, x: 500, y: 300, getVerticalAxisValue: () => -120 });
  assert.ok(older.view.scale > 1, 'API 17 does not call the API 21 touchpad method');
});

test('older phones do not bind mouse-wheel APIs; invalid image metadata cannot erase a loaded picture', () => {
  const old = harness(12).page;
  let registered = 0;
  old.axisModifier.applyNormalAttribute({ onAxisEvent: () => registered++ });
  assert.equal(registered, 0);
  const current = harness().page;
  current.axisModifier.applyNormalAttribute({ onAxisEvent: () => registered++ });
  assert.equal(registered, 1);
  current.zoom(2); const before = current.view;
  for (const [width, height] of [[0, 0], [NaN, 100], [100, Infinity], [-1, 100]]) current.loaded(width, height);
  assert.equal(current.view, before); assert.equal(current.ready(), true);
});

test('layout changes cancel in-flight gesture baselines and keep zoom when the original replaces its thumbnail', () => {
  const { page } = harness();
  page.zoom(2); page.startPan(); page.measure(500, 800);
  assert.equal(page.panning, false); assert.equal(page.view.scale, 2);
  page.source = 'data:image/png;base64,original'; page.sourceChanged(); page.loaded(4000, 2000);
  assert.equal(page.view.scale, 2); assert.equal(page.failed, false); assert.equal(page.decoding, false);
});

const attachmentSource = readFileSync(new URL('../../entry/src/main/ets/features/chat/components/ChatImageAttachment.ets', import.meta.url), 'utf8');
function attachmentHarness() {
  const module = { exports: {} }; const focus = []; let read;
  const selection = [];
  runEts(compileArkUIController(attachmentSource, 'ChatImageAttachment'), { exports: module.exports,
    ModalTransition: { NONE: 0 }, ImageFit: { Cover: 0 }, __nativeDependencies: {
      '@kit.BasicServicesKit': { deviceInfo: { sdkApiVersion: 26 } },
      '../service/ChatTextSelection': { ChatTextSelection: { dismiss: () => selection.push('dismiss') } },
      '../service/ConversationImage': { readConversationImage: (...args) => read(...args) }
    } });
  const page = new module.exports.ChatImageAttachment();
  page.getUIContext = () => ({ getFocusController: () => ({ clearFocus() {}, requestFocus: id => focus.push(id) }) });
  page.imageId = 'picture'; page.detailRef = 'entry:1'; page.thumbnail = 'thumbnail';
  return { page, focus, selection, read: value => { read = value; } };
}

test('image close action is an explicit ArkUI builder, never a plain callback that calls a component class', () => {
  assert.match(source, /@Builder private closeButton\(\) \{\s+IconButton\(/);
  assert.match(source, /PageHeader\(\{ title: this.name, level: 3, accessory: this.closeButton.bind\(this\) \}\)/);
  assert.doesNotMatch(source, /accessory:\s*\([^)]*\)\s*:\s*void\s*=>\s*\{\s*IconButton\(/);
  // A plain callback survives ArkUI compilation verbatim; calling the generated component class then throws.
  const Component = class {};
  assert.throws(() => Component({}), TypeError);
});

test('native modal uses window content, respects safe areas and restores the thumbnail focus on dismissal', async () => {
  const { page, focus, read } = attachmentHarness();
  read(async () => 'original'); await page.openPreview();
  const options = page.previewOptions();
  assert.equal(options.enableSafeArea, true);
  let dismissed = 0; options.onWillDismiss({ dismiss: () => dismissed++ });
  assert.equal(dismissed, 1); assert.equal(page.previewOpen, false); assert.equal(page.previewSource, '');
  options.onDisappear(); assert.deepEqual(focus, ['image-attachment-picture']);
  // Node cannot render this native modal or its gesture bindings.
  assert.match(attachmentSource, /\.bindContentCover\(this\.previewOpen, this\.preview, this\.previewOptions\(\)\)/);
  assert.doesNotMatch(attachmentSource, /\.bindSheet\(/);
});

test('closing a preview cancels pending original loading; a later completion cannot reopen it', async () => {
  const { page, read } = attachmentHarness(); let finish; let current;
  read((_read, _ref, _thumbnail, isCurrent) => { current = isCurrent; return new Promise(resolve => { finish = resolve; }); });
  const pending = page.openPreview(); assert.equal(page.previewBusy, true); assert.equal(current(), true);
  page.closePreview(); assert.equal(current(), false); finish('original'); await pending;
  assert.equal(page.previewOpen, false); assert.equal(page.previewSource, ''); assert.equal(page.previewBusy, false);
});
