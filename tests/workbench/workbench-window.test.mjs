import assert from 'node:assert/strict';
import { test } from 'node:test';
import { loadEts } from '../helpers/ets-loader.mjs';

const flush = async () => { for (let i = 0; i < 12; i++) await Promise.resolve(); };
const deferred = () => { let resolve; const promise = new Promise(r => { resolve = r; }); return { promise, resolve }; };
function fixture(options = {}) {
  const storage = new Map();
  const calls = [];
  const warnings = [];
  let avoidListener;
  const chromeListeners = new Map();
  let density = 2;
  const area = { topRect: { top: 0, height: 0 }, rightRect: { width: 0 }, bottomRect: { height: 0 }, leftRect: { width: 0 } };
  const navigationArea = { bottomRect: { height: 0 } };
  const keyboardArea = { bottomRect: { height: 0 } };
  const fakeWindow = {
    layout: options.initialLayout ?? false,
    bars: ['status', 'navigation'],
    decor: options.decor ?? true,
    width: 1000,
    decorHeight: 37,
    titleButtons: { right: 8, top: 0, width: 120, height: 37 },
    getWindowProperties() { return { isLayoutFullScreen: this.layout, displayId: 0, windowRect: { width: this.width } }; },
    getWindowDecorVisible() { if (options.decorError) throw Error('unavailable'); return this.decor; },
    setWindowDecorVisible(value) { calls.push(['decor', value]); this.decor = value; },
    getWindowDecorHeight() { return this.decorHeight; },
    setWindowDecorHeight(value) { calls.push(['decorHeight', value]); this.decorHeight = value; },
    getTitleButtonRect() { if (options.buttonsError) throw Error('unavailable'); return this.titleButtons; },
    getWindowAvoidArea(type) { return type === 4 ? navigationArea : type === 3 ? keyboardArea : area; },
    getUIContext() { return { px2vp: value => value / density, vp2px: value => value * density }; },
    on(name, callback) { if (name === 'avoidAreaChange') avoidListener = callback; else chromeListeners.set(name, callback); },
    off(name, callback) {
      if (name === 'avoidAreaChange') { assert.equal(callback, avoidListener); avoidListener = undefined; }
      else { assert.equal(chromeListeners.get(name), callback); chromeListeners.delete(name); }
    },
    async setWindowLayoutFullScreen(value) {
      calls.push(['layout', value]);
      await options.layout?.(value);
      this.layout = value;
    },
    async setWindowSystemBarEnable(value) {
      calls.push(['bars', [...value]]);
      await options.bars?.(value);
      this.bars = [...value];
    }
  };
  const { WorkbenchWindowController: controller } = loadEts('entry/src/main/ets/app/WorkbenchWindowController.ets', {
    '@kit.ArkUI': { display: { getDisplayByIdSync: () => ({ densityPixels: 2 }) },
      window: { AvoidAreaType: { TYPE_CUTOUT: 1, TYPE_KEYBOARD: 3, TYPE_NAVIGATION_INDICATOR: 4 } } },
    '@kit.BasicServicesKit': { deviceInfo: { deviceType: options.deviceType ?? 'phone' } },
    '@kit.PerformanceAnalysisKit': { hilog: { warn: (...args) => warnings.push(args) } }
  }, { AppStorage: { setOrCreate: (key, value) => storage.set(key, value) } });
  return { controller, fakeWindow, calls, storage, warnings,
    chromeListeners,
    density: value => { density = value; },
    navigation: height => { navigationArea.bottomRect.height = height; avoidListener?.({ type: 4, area: navigationArea }); },
    keyboard: height => { keyboardArea.bottomRect.height = height; avoidListener?.({ type: 3, area: keyboardArea }); },
    cutout: value => { Object.assign(area, value); avoidListener?.({ type: 1, area }); },
    get subscribed() { return Boolean(avoidListener); } };
}

test('zoom remeasurement keeps physical safe areas without changing fullscreen or system bars', async () => {
  const f = fixture(); f.controller.attach(f.fakeWindow); await flush();
  f.navigation(40); f.cutout({ topRect: { top: 0, height: 60 } });
  assert.equal(f.storage.get('workbenchNavigationBottom'), 20);
  const count = f.calls.length;
  f.density(2.5); f.controller.refreshSafeAreas();
  assert.equal(f.storage.get('workbenchNavigationBottom'), 16);
  assert.equal(f.storage.get('workbenchCutoutTop'), 24);
  assert.equal(f.calls.length, count);
});

test('explicit focus fills the window and hides both system bars; exit restores the normal layout', async () => {
  const f = fixture();
  f.controller.attach(f.fakeWindow);
  await flush();
  f.calls.length = 0;
  f.controller.setFullscreen(true);
  await flush();
  assert.equal(f.fakeWindow.layout, true);
  assert.deepEqual(f.fakeWindow.bars, []);
  f.controller.setFullscreen(false);
  await flush();
  assert.deepEqual(f.calls, [['layout', true], ['bars', []], ['layout', false], ['bars', ['status', 'navigation']]]);
  assert.equal(f.fakeWindow.layout, false);
});

test('exiting while the OS is resizing cancels the obsolete hide-bars operation', async () => {
  const gate = deferred();
  const f = fixture({ layout: value => value ? gate.promise : undefined });
  f.controller.attach(f.fakeWindow);
  await flush();
  f.calls.length = 0;
  f.controller.setFullscreen(true);
  f.controller.setFullscreen(false);
  gate.resolve();
  await flush();
  assert.deepEqual(f.calls, [['layout', true], ['layout', false], ['bars', ['status', 'navigation']]]);
  assert.equal(f.fakeWindow.layout, false);
});

test('rapid repeated toggles serialize native calls and finish at the latest choice', async () => {
  const gate = deferred();
  let block = false;
  const f = fixture({ bars: value => block && value.length === 0 ? gate.promise : undefined });
  f.controller.attach(f.fakeWindow);
  await flush();
  block = true;
  f.controller.setFullscreen(true);
  await flush();
  f.controller.setFullscreen(false);
  f.controller.setFullscreen(true);
  f.controller.setFullscreen(false);
  gate.resolve();
  await flush();
  assert.equal(f.fakeWindow.layout, false);
  assert.deepEqual(f.fakeWindow.bars, ['status', 'navigation']);
  assert.deepEqual(f.calls.at(-1), ['bars', ['status', 'navigation']]);
});

test('backgrounding restores system chrome and foregrounding reapplies the explicit focus choice', async () => {
  const f = fixture();
  f.controller.attach(f.fakeWindow);
  f.controller.setFullscreen(true);
  await flush();
  f.controller.foreground(false);
  await flush();
  assert.equal(f.fakeWindow.layout, false);
  assert.deepEqual(f.fakeWindow.bars, ['status', 'navigation']);
  f.controller.foreground(true);
  await flush();
  assert.equal(f.fakeWindow.layout, true);
  assert.deepEqual(f.fakeWindow.bars, []);
});

test('destroying a window during a pending hide restores chrome and detaches its safe-area listener', async () => {
  const gate = deferred();
  const f = fixture({ bars: value => value.length === 0 ? gate.promise : undefined });
  f.controller.attach(f.fakeWindow);
  await flush();
  f.controller.setFullscreen(true);
  await flush();
  f.controller.detach();
  assert.equal(f.subscribed, false);
  gate.resolve();
  await flush();
  assert.equal(f.fakeWindow.layout, false);
  assert.deepEqual(f.fakeWindow.bars, ['status', 'navigation']);
  assert.equal(f.storage.get('workbenchCutoutTop'), 0);
  assert.equal(f.storage.get('workbenchCutoutRight'), 0);
  assert.equal(f.storage.get('workbenchCutoutBottom'), 0); assert.equal(f.storage.get('workbenchCutoutLeft'), 0);
});

test('a failed layout request still restores bars and does not start an automatic retry loop', async () => {
  let fail = false;
  const f = fixture({ layout: () => { if (fail) throw new Error('window temporarily unavailable'); } });
  f.controller.attach(f.fakeWindow);
  f.controller.setFullscreen(true);
  await flush();
  fail = true;
  f.controller.setFullscreen(false);
  await flush();
  assert.deepEqual(f.fakeWindow.bars, ['status', 'navigation']);
  assert.equal(f.warnings.length, 1);
  const count = f.calls.length;
  await flush();
  assert.equal(f.calls.length, count);
  fail = false;
  f.controller.foreground(true);
  await flush();
  assert.equal(f.fakeWindow.layout, false);
});

test('a pre-existing immersive layout is retained when leaving focus mode', async () => {
  const f = fixture({ initialLayout: true });
  f.controller.attach(f.fakeWindow);
  f.controller.setFullscreen(true);
  await flush();
  f.controller.setFullscreen(false);
  await flush();
  assert.equal(f.fakeWindow.layout, true);
  assert.deepEqual(f.fakeWindow.bars, ['status', 'navigation']);
});

test('cutout changes update content and control insets in vp and reset after detaching', async () => {
  const f = fixture();
  f.controller.attach(f.fakeWindow);
  await flush();
  f.cutout({ topRect: { top: 4, height: 48 }, rightRect: { width: 16 }, bottomRect: { height: 20 }, leftRect: { width: 24 } });
  assert.equal(f.storage.get('workbenchCutoutBottom'), 10); assert.equal(f.storage.get('workbenchCutoutLeft'), 12);
  assert.equal(f.storage.get('workbenchCutoutTop'), 26);
  assert.equal(f.storage.get('workbenchCutoutRight'), 8);
  f.cutout({ topRect: { top: 0, height: 0 }, rightRect: { width: 0 } });
  assert.equal(f.storage.get('workbenchCutoutTop'), 0);
  f.controller.detach();
  f.cutout({ topRect: { top: 0, height: 90 } });
  assert.equal(f.storage.get('workbenchCutoutTop'), 0);
});

test('a focus request made before the native window exists is applied after attachment', async () => {
  const f = fixture();
  f.controller.setFullscreen(true);
  f.controller.attach(f.fakeWindow);
  await flush();
  assert.equal(f.fakeWindow.layout, true);
  assert.deepEqual(f.fakeWindow.bars, []);
});


test('gesture and keyboard insets follow window changes without toggling chrome, and reset on detach', async () => {
  const f = fixture();
  f.controller.attach(f.fakeWindow);
  await flush();
  const callsBefore = f.calls.length;
  f.navigation(56);
  assert.equal(f.storage.get('workbenchNavigationBottom'), 28);
  f.keyboard(700);
  assert.equal(f.storage.get('workbenchKeyboardVisible'), true);
  f.keyboard(0);
  assert.equal(f.storage.get('workbenchKeyboardVisible'), false);
  f.navigation(32);
  assert.equal(f.storage.get('workbenchNavigationBottom'), 16);
  assert.equal(f.calls.length, callsBefore);
  f.controller.detach();
  f.navigation(56);
  f.keyboard(700);
  assert.equal(f.storage.get('workbenchNavigationBottom'), 0);
  assert.equal(f.storage.get('workbenchKeyboardVisible'), false);
});

test('phones and tablets keep their existing window chrome even on a wide screen',async()=>{
 for(const deviceType of ['phone','tablet']){
  const f=fixture({deviceType,decorError:true});f.controller.attach(f.fakeWindow);await flush();
  const before=f.calls.length;f.controller.contentReady();f.controller.refreshSafeAreas();
  assert.equal(f.calls.length,before);assert.equal(f.storage.get('workbenchWindowChrome').enabled,false);
  assert.equal(f.chromeListeners.size,0);assert.equal(f.warnings.length,0);
 }
});

test('desktop title bars integrate only after content loads and controls track zoom and resizing without maximizing',async()=>{
 const f=fixture({deviceType:'2in1'});f.controller.attach(f.fakeWindow);await flush();
 assert.equal(f.fakeWindow.decor,true);f.calls.length=0;f.controller.contentReady();
 assert.deepEqual(f.calls,[['decor',false],['decorHeight',68]]);assert.equal(f.fakeWindow.layout,false);
 assert.equal(f.storage.get('workbenchWindowChrome').windowWidth,500);
 assert.equal(f.storage.get('workbenchWindowChrome').width,120);
 f.controller.contentReady();assert.equal(f.calls.length,2);assert.equal(f.chromeListeners.size,2);
 f.density(2.5);f.controller.refreshSafeAreas();
 assert.equal(f.fakeWindow.decorHeight,68,'native decoration already follows custom window density');
 assert.equal(f.storage.get('workbenchWindowChrome').windowWidth,400);
 assert.equal(f.storage.get('workbenchWindowChrome').width,120);
 const {windowHeaderInset}=loadEts('entry/src/main/ets/shared/model/WindowChrome.ets');
 for(const percent of [80,100,115,125,140,100]){
  const density=2*percent/100;
  f.density(density);f.controller.refreshSafeAreas();
  const chrome=f.storage.get('workbenchWindowChrome');
  assert.equal(f.fakeWindow.decorHeight,68);
  assert.equal(chrome.right,8);assert.equal(chrome.width,120);
  const inset=windowHeaderInset(chrome,chrome.windowWidth-200,0,200,68,8);
  const nativeLeft=(chrome.windowWidth-128)*density;
  const contentRight=(chrome.windowWidth-inset)*density;
  assert.ok(contentRight<=nativeLeft-8*density+0.001,'split toolbar keeps its physical gap at '+percent+'%');
 }
 f.density(2.5);f.controller.refreshSafeAreas();
 f.fakeWindow.width=1600;f.chromeListeners.get('windowSizeChange')({width:1600,height:900});
 assert.equal(f.storage.get('workbenchWindowChrome').windowWidth,640);
 f.fakeWindow.titleButtons={right:0,top:0,width:100,height:37};f.chromeListeners.get('windowTitleButtonRectChange')(f.fakeWindow.titleButtons);
 assert.equal(f.storage.get('workbenchWindowChrome').width,100);assert.equal(f.calls.length,2);
 f.controller.detach();await flush();assert.equal(f.fakeWindow.decor,true);assert.equal(f.chromeListeners.size,0);
 assert.equal(f.fakeWindow.decorHeight,37);
 assert.equal(f.storage.get('workbenchWindowChrome').enabled,false);
});

test('only fullscreen dock changes the native desktop controls to match the compact bar', async () => {
  for (const deviceType of ['pc', '2in1']) {
    const f = fixture({ deviceType });
    f.controller.attach(f.fakeWindow);
    f.controller.contentReady();
    f.controller.setFullscreen(true, true);
    await flush();
    assert.equal(f.fakeWindow.decorHeight, 44);
    f.controller.foreground(false);
    f.controller.foreground(true);
    f.controller.refreshSafeAreas();
    assert.equal(f.fakeWindow.decorHeight, 44);
    f.controller.setFullscreen(true);
    assert.equal(f.fakeWindow.decorHeight, 68);
    f.controller.setFullscreen(true, true);
    f.controller.setFullscreen(false);
    assert.equal(f.fakeWindow.decorHeight, 68);
    f.controller.detach();
    await flush();
    assert.equal(f.fakeWindow.decorHeight, 37);
  }
});

test('a desktop that cannot report native control positions retains the original title bar',async()=>{
 const f=fixture({deviceType:'pc',buttonsError:true});f.controller.attach(f.fakeWindow);await flush();f.controller.contentReady();
 assert.equal(f.fakeWindow.decor,true);assert.equal(f.chromeListeners.size,0);assert.equal(f.storage.get('workbenchWindowChrome').enabled,false);
});

test('native control avoidance belongs only to headers intersecting their window region',()=>{
 const {windowHeaderInset}=loadEts('entry/src/main/ets/shared/model/WindowChrome.ets');
 const chrome={enabled:true,windowWidth:1000,right:12,top:0,width:132,height:37};
 assert.equal(windowHeaderInset(chrome,0,0,1000,68,8),152);
 assert.equal(windowHeaderInset(chrome,700,0,300,44,8),152);
 assert.equal(windowHeaderInset(chrome,0,0,240,56,8),0,'left navigation keeps its full width');
 assert.equal(windowHeaderInset(chrome,0,70,1000,44,8),0,'lower file and terminal headers need no extra space');
 assert.equal(windowHeaderInset(chrome,300,150,700,68,8),0,'dialogs must not inherit top-window padding');
 assert.equal(windowHeaderInset({...chrome,enabled:false},0,0,1000,68,8),0);
 assert.equal(windowHeaderInset({...chrome,width:0,height:0},0,0,1000,68,8),0);
});
