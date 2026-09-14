import { test } from 'node:test';
import assert from 'node:assert/strict';
import { loadEts } from '../helpers/ets-loader.mjs';

const model = loadEts('entry/src/main/ets/features/terminal/model/TerminalPreferences.ets');
const plain = value => JSON.parse(JSON.stringify(value));

function storeHarness(initial) {
  const path = '/app/terminal-preferences-v1.json';
  const files = new Map(initial === undefined ? [] : [[path, Buffer.from(initial)]]);
  const handles = new Map(); let nextFd = 0, failing = '', writes = 0;
  const fileIo = {
    OpenMode: { CREATE: 1, READ_WRITE: 2, TRUNC: 4 },
    accessSync(name) { return files.has(name); },
    statSync(name) { return { size: files.get(name).byteLength }; },
    readTextSync(name) { return files.get(name).toString('utf8'); },
    openSync(name) {
      if (failing === 'open') throw Error('open failed');
      files.set(name, Buffer.alloc(0)); const fd = ++nextFd; handles.set(fd, name); return { fd };
    },
    writeSync(fd, value) {
      writes++;
      if (failing === 'write') return 0;
      const part = Buffer.from(value).subarray(0, 7), name = handles.get(fd);
      files.set(name, Buffer.concat([files.get(name), part])); return part.length;
    },
    fsyncSync() { if (failing === 'fsync') throw Error('fsync failed'); },
    closeSync(file) { handles.delete(file.fd); },
    renameSync(from, to) {
      if (failing === 'rename') throw Error('rename failed');
      files.set(to, files.get(from)); files.delete(from);
    }
  };
  const { TerminalPreferencesStore } = loadEts('entry/src/main/ets/features/terminal/service/TerminalPreferencesStore.ets', {
    '@kit.CoreFileKit': { fileIo }, '@kit.ArkTS': { util: { TextEncoder: class {
      encodeInto(value) { return new TextEncoder().encode(value); }
    } } }, '../model/TerminalPreferences': model
  });
  const createStore = () => new TerminalPreferencesStore({ filesDir: '/app' });
  return { store: createStore(), createStore, text: () => files.get(path)?.toString('utf8'),
    disk: () => JSON.parse(files.get(path).toString('utf8')), fail: stage => { failing = stage; }, handles,
    writeCount: () => writes };
}

test('terminal preferences default to JetBrains Mono 14 without writing a first-launch file', () => {
  const h = storeHarness();
  assert.deepEqual(plain(h.store.load()), { fontId: 'jetbrains-mono', fontSize: 14 });
  assert.equal(h.text(), undefined); assert.equal(h.writeCount(), 0);
  const received = h.store.load(); received.fontId = 'hack'; received.fontSize = 22;
  assert.deepEqual(plain(h.store.load()), { fontId: 'jetbrains-mono', fontSize: 14 });
  const defaults = model.defaultTerminalPreferences(); defaults.fontSize = 20;
  assert.equal(model.defaultTerminalPreferences().fontSize, 14);
});

test('only supported font IDs and integer sizes 12 through 22 are accepted', () => {
  for (const fontId of ['jetbrains-mono', 'fira-code', 'hack', 'system-mono']) {
    for (let fontSize = 12; fontSize <= 22; fontSize++) assert.equal(model.validTerminalPreferences({ fontId, fontSize }), true);
  }
  for (const value of [undefined, null, false, [], {}, { fontId: 'unknown', fontSize: 14 },
    { fontId: 'hack', fontSize: 11 }, { fontId: 'hack', fontSize: 23 }, { fontId: 'hack', fontSize: 14.5 },
    { fontId: 'hack', fontSize: '14' }, { fontId: 'hack', fontSize: NaN }, { fontId: 'hack', fontSize: Infinity }]) {
    assert.equal(model.validTerminalPreferences(value), false);
    const h = storeHarness(); assert.throws(() => h.store.save(value), /12–22/);
    assert.equal(h.text(), undefined); assert.equal(h.writeCount(), 0);
  }
  assert.equal(model.terminalFontChoice('unknown').id, 'jetbrains-mono');
});

test('size controls preserve the selected font and stop at each endpoint', () => {
  const selected = { fontId: 'fira-code', fontSize: 14 };
  assert.deepEqual(plain(model.resizeTerminalFont(selected, 1)), { fontId: 'fira-code', fontSize: 15 });
  assert.deepEqual(selected, { fontId: 'fira-code', fontSize: 14 });
  assert.equal(model.resizeTerminalFont({ fontId: 'hack', fontSize: 12 }, -1).fontSize, 12);
  assert.equal(model.resizeTerminalFont({ fontId: 'hack', fontSize: 22 }, 1).fontSize, 22);
});

test('appearance persistence copies only allowed fields, handles partial writes and survives a fresh store', () => {
  const h = storeHarness(JSON.stringify({ fontId: 'hack', fontSize: 18, ignored: 'legacy metadata' }));
  assert.deepEqual(plain(h.store.load()), { fontId: 'hack', fontSize: 18 });
  const next = { fontId: 'system-mono', fontSize: 12, apiKey: 'never-serialize-extra-fields' };
  h.store.save(next); next.fontSize = 22;
  assert.deepEqual(h.disk(), { fontId: 'system-mono', fontSize: 12 });
  assert.deepEqual(plain(h.createStore().load()), h.disk());
  assert.equal(h.store.load().fontSize, 12); assert.equal(h.text().includes('apiKey'), false);
  assert.ok(h.writeCount() > 1); assert.equal(h.handles.size, 0);
});

test('malformed appearance settings are reported without overwriting and can be explicitly replaced', () => {
  for (const original of ['{', 'null', '[]', '{"fontId":"old-font","fontSize":14}',
    '{"fontId":"hack","fontSize":99}', ' '.repeat(4097)]) {
    const h = storeHarness(original);
    assert.throws(() => h.store.load(), /配置/);
    assert.throws(() => h.store.load(), /配置/);
    assert.equal(h.text(), original); assert.equal(h.writeCount(), 0);
    h.store.save({ fontId: 'hack', fontSize: 16 });
    assert.deepEqual(plain(h.store.load()), { fontId: 'hack', fontSize: 16 });
    assert.deepEqual(plain(h.createStore().load()), h.disk());
  }
});

test('failed atomic writes leave the previous live and saved settings intact and allow retry', () => {
  for (const stage of ['open', 'write', 'fsync', 'rename']) {
    const h = storeHarness(); h.store.save({ fontId: 'hack', fontSize: 18 });
    const before = h.text(); h.fail(stage);
    assert.throws(() => h.store.save({ fontId: 'fira-code', fontSize: 16 }));
    assert.equal(h.text(), before);
    assert.deepEqual(plain(h.store.load()), { fontId: 'hack', fontSize: 18 });
    assert.equal(h.handles.size, 0);
    h.fail(''); h.store.save({ fontId: 'fira-code', fontSize: 16 });
    assert.deepEqual(h.disk(), { fontId: 'fira-code', fontSize: 16 });
    assert.deepEqual(plain(h.createStore().load()), h.disk());
  }
});
