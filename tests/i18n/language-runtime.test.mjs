import { zh } from '../helpers/localization.mjs';
import assert from 'node:assert/strict';
import { test } from 'node:test';
import { loadEts } from '../helpers/ets-loader.mjs';
import { localizationHarness } from '../helpers/localization.mjs';

const localeModule = 'entry/src/main/ets/shared/i18n/Localization.ets';
const runtimeModule = 'entry/src/main/ets/app/LanguageRuntime.ets';
const resource = name => ({ id: name });

// Mock only native resource/ability/storage boundaries; execute the production runtime and formatter.
function resourceManager(events = [], api = 18) {
  return {
    getConfigurationSync: () => ({ locale: 'zh-CN', colorMode: 0 }),
    getOverrideResourceManager(configuration) {
      events.push(['resources', configuration.locale]);
      const native = localizationHarness({ language: configuration.locale });
      const pluralTemplate = (id, quantity) => {
        assert.equal(id, 'test_task_count');
        return configuration.locale.startsWith('zh') ? '%1$d 项任务，%2$s' : quantity === 1 ? '%1$d task, %2$s' : '%1$d tasks, %2$s';
      };
      const manager = {
        getStringSync: (id, ...args) => native.localization.localized(resource(id), ...args),
        getPluralStringValueSync(id, quantity) {
          events.push(['plural-api12', id, quantity]);
          return pluralTemplate(id, quantity);
        }
      };
      if (api >= 18) manager.getIntPluralStringValueSync = (id, quantity, ...args) => {
        events.push(['plural-api18', id, quantity, ...args]);
        return pluralTemplate(id, quantity).replace(/%(\d+)\$[dsf]/g, (_token, index) => String(args[Number(index) - 1]));
      };
      return manager;
    }
  };
}

function harness({ saved, system = 'zh-CN', api = 18 } = {}) {
  const localizer = loadEts(localeModule);
  const events = [], appStorage = new Map(), failure = { write: false, preferred: false, apply: false };
  let disk = saved === undefined ? undefined : JSON.stringify({ language: saved });
  let systemLanguage = system, preferred = saved && saved !== 'system' ? saved : 'default';
  const manager = resourceManager(events, api);
  const application = {
    setLanguage(language) {
      events.push(['apply', language]);
      if (failure.apply) { failure.apply = false; throw new Error('native apply failed'); }
      // HarmonyOS may synchronously report a configuration change here.
      runtime.refresh();
    },
    killAllProcesses() { throw new Error('language switch must not kill app processes'); },
    restartApp() { throw new Error('language switch must not restart the app'); }
  };
  const context = {
    filesDir: '/app', resourceManager: manager, getApplicationContext: () => application,
    terminateSelf() { throw new Error('language switch must not terminate the ability'); },
    windowStage: { loadContent() { throw new Error('language switch must not recreate the page'); } }
  };
  const kit = { i18n: { System: {
    getSystemLanguage: () => systemLanguage,
    setAppPreferredLanguage(language) {
      events.push(['preferred', language]);
      if (failure.preferred) { failure.preferred = false; throw new Error('native preference failed'); }
      preferred = language;
    }
  } } };
  const { LanguageRuntime: runtime } = loadEts(runtimeModule, {
    './TaskSurfaceRuntime': { TaskSurfaceRuntime: { languageChanged: () => events.push(['surface']) } },
    '../core/storage/SettingsFile': {
      readSettingsFile(path, limit) { assert.equal(path, '/app/app-language.json'); assert.equal(limit, 1024); return disk; },
      writeSettingsFile(path, contents) {
        assert.equal(path, '/app/app-language.json'); events.push(['write', JSON.parse(contents).language]);
        if (failure.write) throw new Error('storage unavailable');
        disk = contents;
      }
    }
  }, {
    AppStorage: { get: key => appStorage.get(key), setOrCreate: (key, value) => appStorage.set(key, value) },
    __nativeDependencies: { '../shared/i18n/Localization': localizer, '@kit.LocalizationKit': kit }
  });
  return { runtime, localizer, context, events, appStorage, failure, manager,
    system: value => { systemLanguage = value; }, raw: value => { disk = value; },
    disk: () => disk, preferred: () => preferred };
}

test('startup resolves saved resources before page load and applies live override only after attach', () => {
  const h = harness({ saved: 'en' });
  h.runtime.configure(h.context);
  assert.equal(h.runtime.preference(), 'en');
  assert.equal(h.localizer.localized(resource('app.string.settings_language')), 'Language');
  assert.equal(h.events.some(([event]) => event === 'apply' || event === 'write'), false);
  assert.throws(() => h.runtime.setPreference('zh-Hans'), /not ready/);
  h.runtime.refresh();
  assert.equal(h.events.some(([event]) => event === 'apply'), false);
  h.runtime.attach();
  assert.deepEqual(h.events.filter(([event]) => event === 'apply'), [['apply', 'en']]);
  assert.equal(h.appStorage.get('appLanguageRevision'), 1);
  assert.equal(h.events.filter(([event]) => event === 'surface').length, 1);
});

test('switch persists before changing native preference and updates in place without page or task teardown', () => {
  const h = harness(); h.runtime.configure(h.context); h.runtime.attach(); h.events.length = 0;
  h.runtime.setPreference('en');
  assert.deepEqual(h.events.map(([event]) => event), ['write', 'preferred', 'apply', 'resources', 'surface']);
  assert.equal(JSON.parse(h.disk()).language, 'en');
  assert.equal(h.preferred(), 'en');
  assert.equal(h.runtime.preference(), 'en');
  assert.equal(h.localizer.localizationLocale(), 'en');
  assert.equal(h.appStorage.get('appLanguageRevision'), 2);
  h.events.length = 0; h.runtime.setPreference('en'); assert.deepEqual(h.events, []);
});

for (const stage of ['write', 'preferred', 'apply']) {
  test(`failure at ${stage} rolls back preference and keeps previous resources usable`, () => {
    const h = harness({ saved: 'zh-Hans' }); h.runtime.configure(h.context); h.runtime.attach();
    h.failure[stage] = true;
    assert.throws(() => h.runtime.setPreference('en'), /unavailable|failed/);
    assert.equal(h.runtime.preference(), 'zh-Hans');
    assert.equal(h.preferred(), 'zh-Hans');
    assert.equal(JSON.parse(h.disk()).language, 'zh-Hans');
    assert.equal(h.localizer.localized(resource('app.string.settings_language')), zh('settings_language'));
    h.failure[stage] = false;
    h.runtime.setPreference('en');
    assert.equal(h.localizer.localized(resource('app.string.settings_language')), 'Language');
  });
}

test('follow system refreshes on foreground changes; explicit language ignores system changes', () => {
  const h = harness(); h.runtime.configure(h.context); h.runtime.attach();
  h.system('en'); h.runtime.refresh();
  assert.equal(h.runtime.preference(), 'system');
  assert.equal(h.localizer.localizationLocale(), 'en');
  assert.equal(h.disk(), undefined, 'following the system does not create a fixed preference');
  h.runtime.setPreference('zh-Hans'); h.system('fr'); h.events.length = 0; h.runtime.refresh();
  assert.deepEqual(h.events, []);
  h.runtime.setPreference('system');
  assert.equal(h.preferred(), 'default');
  assert.equal(h.localizer.localizationLocale(), 'fr');
  assert.equal(h.localizer.localized(resource('app.string.settings_language')), 'Language', 'unsupported system locale uses English resources');
});

test('changing only the preference mode still increments the revision when the effective language is unchanged', () => {
  const h = harness({ saved: 'en', system: 'en' }); h.runtime.configure(h.context); h.runtime.attach();
  const revision = h.appStorage.get('appLanguageRevision'); h.runtime.setPreference('system');
  assert.equal(h.appStorage.get('appLanguageRevision'), revision + 1);
  assert.equal(h.preferred(), 'default'); assert.equal(JSON.parse(h.disk()).language, 'system');
});

test('invalid saved preferences preserve the file, report the error, and leave language selection recoverable', () => {
  const h = harness(); h.raw('{broken'); h.runtime.configure(h.context);
  assert.equal(h.disk(), '{broken'); assert.ok(h.appStorage.get('appLanguageError'));
  assert.equal(h.runtime.preference(), 'system'); h.runtime.attach(); h.runtime.setPreference('en');
  assert.equal(h.appStorage.get('appLanguageError'), '');
  assert.equal(JSON.parse(h.disk()).language, 'en');
});

test('the independent form process reads saved language without applying an app-window override', () => {
  const h = harness({ saved: 'en' }); h.runtime.configureForm(h.context);
  assert.equal(h.localizer.localized(resource('app.string.settings_language')), 'Language');
  assert.equal(h.events.some(([event]) => ['apply', 'preferred', 'surface', 'write'].includes(event)), false);
});

test('actual formatting helper resolves positional arguments after switching between English and Chinese', () => {
  const localizer = loadEts(localeModule), manager = resourceManager();
  assert.throws(() => localizer.localized(resource('app.string.settings_language')), /not initialized/);
  localizer.configureLocalization(manager, 'en');
  assert.equal(localizer.localized(resource('app.string.settings_version_build'), '1.2', 15), 'Version 1.2 · Build 15');
  localizer.configureLocalization(manager, 'zh-Hans');
  assert.equal(localizer.localized(resource('app.string.settings_version_build'), '1.2', 15), '版本 1.2 · 构建 15');
});

for (const api of [12, 18]) {
  test(`plural formatting on API ${api} selects quantity and substitutes all arguments in both languages`, () => {
    const localizer = loadEts(localeModule), events = [], manager = resourceManager(events, api);
    localizer.configureLocalization(manager, 'en');
    assert.equal(localizer.localizedQuantity(resource('test_task_count'), 1, 1, 'ready'), '1 task, ready');
    assert.equal(localizer.localizedQuantity(resource('test_task_count'), 2, 2, 'ready'), '2 tasks, ready');
    localizer.configureLocalization(manager, 'zh-Hans');
    assert.equal(localizer.localizedQuantity(resource('test_task_count'), 2, 2, '就绪'), '2 项任务，就绪');
    assert.equal(events.filter(([event]) => event === `plural-api${api === 12 ? 12 : 18}`).length, 3);
    assert.equal(events.some(([event]) => event === `plural-api${api === 12 ? 18 : 12}`), false);
  });
}

test('ability recreation resets the live-window guard until the replacement page has loaded', () => {
  const h = harness(); h.runtime.configure(h.context); h.runtime.attach();
  h.system('en'); h.events.length = 0;
  h.runtime.configure({ ...h.context });
  h.runtime.refresh();
  assert.equal(h.events.some(([event]) => event === 'apply'), false);
  assert.throws(() => h.runtime.setPreference('zh-Hans'), /not ready/);
  h.runtime.attach();
  assert.deepEqual(h.events.filter(([event]) => event === 'apply'), [['apply', 'en']]);
  assert.equal(h.localizer.localized(resource('app.string.settings_language')), 'Language');
});

test('destroying only the window stage prevents native updates until a new stage attaches', () => {
  const h = harness({ saved: 'en', system: 'en' }); h.runtime.configure(h.context); h.runtime.attach();
  h.runtime.detach(); h.events.length = 0; h.runtime.refresh();
  assert.deepEqual(h.events, []);
  assert.throws(() => h.runtime.setPreference('zh-Hans'), /not ready/);
  h.runtime.attach();
  assert.deepEqual(h.events.filter(([event]) => event === 'apply'), [['apply', 'en']], 'same locale must still be applied to the new stage');
  h.events.length = 0; h.runtime.refresh(); assert.deepEqual(h.events, []);
});
