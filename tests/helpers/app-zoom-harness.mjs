import { loadEts } from './ets-loader.mjs';

export const zoom = loadEts('entry/src/main/ets/core/settings/AppZoom.ets');
export function zoomHarness(options = {}) {
  let stored = options.stored, writeFailure = false, nativeFailure = false;
  let systemDensity = options.density ?? 2.75, windowDensity = systemDensity;
  const storage = new Map(), writes = [], densities = [], listeners = new Map(), displayListeners = new Map();
  const mainWindow = {
    getWindowProperties: () => ({ displayId: 1 }),
    on: (name, listener) => listeners.set(name, listener), off: name => listeners.delete(name)
  };
  const stage = { getMainWindowSync: () => mainWindow, setCustomDensity(value, children) {
    if (nativeFailure) throw Error('native failure');
    windowDensity = value === -1 ? systemDensity : value; densities.push([value, children]);
  } };
  const { AppZoomRuntime: runtime } = loadEts('entry/src/main/ets/app/AppZoomRuntime.ets', {
    '@kit.ArkUI': { display: {
      getDisplayByIdSync: () => ({ densityPixels: systemDensity }),
      on: (name, listener) => displayListeners.set(name, listener), off: name => displayListeners.delete(name)
    } },
    '@kit.BasicServicesKit': { deviceInfo: { sdkApiVersion: options.api ?? 26 } },
    '../core/settings/AppZoom': zoom,
    '../core/storage/SettingsFile': {
      readSettingsFile: () => stored,
      writeSettingsFile: (_path, value) => { if (writeFailure) throw Error('disk full'); stored = value; writes.push(value); }
    }
  }, { AppStorage: { setOrCreate(key, value) { storage.set(key, value); options.onStorage?.(key, value); } } });
  runtime.configure({ filesDir: '/app' }); runtime.attach(stage);
  return { runtime, storage, writes, densities, stage, listeners, displayListeners,
    saved: () => stored, fail: value => { writeFailure = value; }, failNative: value => { nativeFailure = value; },
    density: () => windowDensity, systemDensity: () => systemDensity,
    changeDensity(value) { systemDensity = value; listeners.get('systemDensityChange')?.(value); },
    changeDisplay(value) { systemDensity = value; displayListeners.get('change')?.(1); }
  };
}
