import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { createHash, randomUUID } from 'node:crypto';
import { loadEts } from '../helpers/ets-loader.mjs';
const base = 'entry/src/main/ets/';
const models = loadEts(base + 'core/files/LocalWorkspaceModels.ets');
function fixture(t) {
  const directory = fs.mkdtempSync(path.join(os.tmpdir(), 'agentgo-files-'));
  t.after(() => fs.rmSync(directory, { recursive: true, force: true }));
  fs.mkdirSync(path.join(directory, 'local-workspace'));
  let selected = [], saved = [], failWrite = false;
  const io = {
    OpenMode: { READ_ONLY: fs.constants.O_RDONLY, WRITE_ONLY: fs.constants.O_WRONLY, CREATE: fs.constants.O_CREAT, TRUNC: fs.constants.O_TRUNC },
    accessSync: fs.existsSync, mkdirSync: fs.mkdirSync, lstatSync: fs.lstatSync, listFileSync: fs.readdirSync,
    openSync: (name, flags) => ({ fd: fs.openSync(name, flags) }), closeSync: file => fs.closeSync(typeof file === 'number' ? file : file.fd),
    statSync: value => typeof value === 'number' ? fs.fstatSync(value) : fs.statSync(value),
    readSync: (fd, buffer) => fs.readSync(fd, new Uint8Array(buffer)),
    writeSync: (fd, buffer) => { if (failWrite) throw Error('disk full'); return fs.writeSync(fd, new Uint8Array(buffer)); },
    fsyncSync: fs.fsyncSync, renameSync: fs.renameSync, unlinkSync: fs.unlinkSync,
    copyFile: async (source, destination) => {
      const bytes = typeof source === 'number' ? fs.readFileSync(source) : fs.readFileSync(source);
      fs.writeFileSync(destination, bytes);
    }
  };
  const { LocalWorkspaceStore } = loadEts(base + 'core/files/LocalWorkspaceStore.ets', {
    '@kit.CoreFileKit': { fileIo: io, picker: { DocumentViewPicker: class { async select() { return selected; } async save() { return saved; } } }, fileUri: { FileUri: class { constructor(uri) { this.name = path.basename(uri); } } } },
    '@kit.ArkTS': { util: { generateRandomUUID: () => randomUUID(), TextEncoder: class { encodeInto(s) { return s ? new TextEncoder().encode(s) : undefined; } }, TextDecoder: class { constructor(encoding, options) { this.decoder = new TextDecoder(encoding, options); } decodeToString(bytes) { return this.decoder.decode(bytes); } } } },
    '@kit.CryptoArchitectureKit': { cryptoFramework: { createMd: () => { const hash = createHash('sha256'); return { async update({ data }) { hash.update(data); }, async digest() { return { data: hash.digest() }; } }; } } },
    './LocalWorkspaceModels': models
  });
  const store = new LocalWorkspaceStore({ filesDir: directory });
  const { LocalWorkspaceController } = loadEts(base + 'features/workspace/service/LocalWorkspaceController.ets', {
    '../../../core/files/LocalWorkspaceModels': models
  });
  return { directory, root: path.join(directory, 'local-workspace'), store, controller: new LocalWorkspaceController(store),
    select: values => { selected = values; }, save: values => { saved = values; }, failWrite: () => { failWrite = true; } };
}
test('virtual paths reject traversal, app data, reserved staging paths and symlinks', async t => {
  const { store, directory, root } = fixture(t);
  for (const input of ['/etc/passwd', '../secret', '/workspace/a/../../secret', '/workspace/./a', '/workspace/.agentgo-stage-x', 'a\\b', '\0']) assert.throws(() => models.localWorkspacePath(input));
  assert.equal(models.localWorkspacePath('notes.md'), '/workspace/notes.md');
  fs.writeFileSync(path.join(directory, 'secret'), 'credential');
  fs.symlinkSync(directory, path.join(root, 'escape'));
  fs.symlinkSync(path.join(directory, 'missing'), path.join(root, 'dangling'));
  await assert.rejects(store.read('escape/secret'), /符号链接/);
  await assert.rejects(store.write('dangling', 'bad', 'missing'), /符号链接/);
  assert.equal((await store.list()).entries.length, 0);
});
test('writes preserve UTF-8, BOM and CRLF; stale and competing revisions never overwrite', async t => {
  const { store } = fixture(t);
  const content = '\ufeff你好\r\nsecond\r\n';
  const doc = await store.write('hello.md', content, 'missing');
  assert.equal((await store.read('hello.md')).content, content);
  await assert.rejects(store.write('hello.md', 'replace', 'missing'), /已被修改/);
  const results = await Promise.allSettled([store.write('hello.md', 'one', doc.revision), store.write('hello.md', 'two', doc.revision)]);
  assert.equal(results.filter(result => result.status === 'fulfilled').length, 1);
  assert.equal((await store.read('hello.md')).content, 'one');
});
test('atomic write failures keep old bytes and clean staging files', async t => {
  const { store, root, failWrite } = fixture(t);
  const doc = await store.write('keep.txt', 'old', 'missing'); failWrite();
  await assert.rejects(store.write('keep.txt', 'new', doc.revision), /disk full/);
  assert.equal(fs.readFileSync(path.join(root, 'keep.txt'), 'utf8'), 'old');
  assert.deepEqual(fs.readdirSync(root), ['keep.txt']);
});
test('exact edits reject ambiguous matches and search reports text line numbers and binary skips', async t => {
  const { store, root } = fixture(t);
  await store.mkdir('notes');
  const doc = await store.write('notes/a.txt', 'hello\nhello world\n', 'missing');
  await assert.rejects(store.edit(doc.path, 'hello', 'bye', doc.revision), /不唯一/);
  await assert.rejects(store.edit(doc.path, '', 'bye', doc.revision), /不能为空/);
  await store.edit(doc.path, 'hello world', '世界', doc.revision);
  fs.writeFileSync(path.join(root, 'binary.bin'), Buffer.from([0, 255]));
  const result = await store.search('/workspace', '世界', true);
  assert.equal(result.matches[0].line, 2); assert.equal(result.matches[0].path, '/workspace/notes/a.txt'); assert.equal(result.skipped, 1);
  assert.equal((await store.search('/workspace', 'a.txt')).matches.length, 1);
  await assert.rejects(store.write('big', '中'.repeat(100000), 'missing'), /256 KiB/);
});
test('imports avoid overwrites, export binary and empty files, and respect picker cancellation', async t => {
  const f = fixture(t), source = path.join(f.directory, 'binary.bin'), destination = path.join(f.directory, 'exported.bin');
  fs.writeFileSync(source, Buffer.from([0, 255, 42])); f.select([source]);
  assert.equal((await f.store.importFiles('/workspace'))[0], '/workspace/binary.bin');
  assert.equal((await f.store.importFiles('/workspace'))[0], '/workspace/(1) binary.bin');
  fs.writeFileSync(destination, ''); f.save([destination]);
  assert.equal(await f.store.exportFile('binary.bin'), true); assert.deepEqual(fs.readFileSync(destination), fs.readFileSync(source));
  await f.store.write('empty', '', 'missing'); await f.store.exportFile('empty'); assert.equal(fs.statSync(destination).size, 0);
  f.save([]); assert.equal(await f.store.exportFile('empty'), false);
  f.select([]); assert.equal((await f.store.importFiles('/workspace')).length, 0);
});
test('controller retains drafts through navigation and conflicts; export waits for a saved version', async t => {
  const { store, controller } = fixture(t);
  const doc = await store.write('draft.txt', 'before', 'missing');
  const entry = { name: 'draft.txt', path: doc.path, directory: false, size: 6 };
  await controller.open(entry); controller.edit(); controller.draft('my draft');
  assert.equal(controller.back(), true); await controller.open(entry); assert.equal(controller.view().selected.draft, 'my draft');
  await controller.exportFile(); assert.match(controller.view().error, /先保存/);
  await store.write(doc.path, 'another writer', doc.revision);
  await controller.save(); assert.match(controller.view().error, /已被修改/);
  assert.equal(controller.view().selected.draft, 'my draft');
  assert.equal((await store.read(doc.path)).content, 'another writer');
});


test('empty text works when the native encoder returns undefined for an empty string', async t => {
 const {store}=fixture(t); const doc=await store.write('empty.txt','','missing');
 assert.equal(doc.revision,'sha256:e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855');
 assert.equal((await store.read('empty.txt')).content,'');
});

test('large previews stay bounded while the stored and editable document remains complete', async t => {
 const {store,controller}=fixture(t),content='line\n'.repeat(20000);
 const doc=await store.write('many-lines.txt',content,'missing');
 const preview=models.localTextPreview(content);assert.equal(preview.truncated,true);assert.equal(preview.text.split('\n').length,4000);
 await controller.open({name:'many-lines.txt',path:doc.path,directory:false,size:content.length});
 assert.equal(controller.view().selected.draft,content);
});
