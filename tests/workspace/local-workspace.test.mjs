import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { createHash, randomUUID } from 'node:crypto';
import { loadEts } from '../helpers/ets-loader.mjs';
import { zh } from '../helpers/localization.mjs';
const base = 'entry/src/main/ets/';
const models = loadEts(base + 'core/files/LocalWorkspaceModels.ets');
function fixture(t, { stripDecoderBom = false } = {}) {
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
    copyFileSync: fs.copyFileSync, fsyncSync: fs.fsyncSync, renameSync: fs.renameSync, unlinkSync: fs.unlinkSync,
    copyFile: async (source, destination) => {
      const bytes = typeof source === 'number' ? fs.readFileSync(source) : fs.readFileSync(source);
      fs.writeFileSync(destination, bytes);
    }
  };
  const { LocalWorkspaceStore } = loadEts(base + 'core/files/LocalWorkspaceStore.ets', {
    '@kit.CoreFileKit': { fileIo: io, picker: { DocumentViewPicker: class { async select() { return selected; } async save() { return saved; } } }, fileUri: { getUriFromPath:name=>'file://'+encodeURI(name), FileUri: class { constructor(uri) { this.name = path.basename(uri); } } } },
    '@kit.ArkTS': { util: { generateRandomUUID: () => randomUUID(), TextEncoder: class { encodeInto(s) { return s ? new TextEncoder().encode(s) : undefined; } }, TextDecoder: class { static create(...args) { return new this(...args); } constructor(encoding, options) { this.decoder = new TextDecoder(encoding, stripDecoderBom ? { ...options, ignoreBOM: false } : options); } decodeToString(bytes,options) { return this.decoder.decode(bytes,options); }  } } },
    '@kit.CryptoArchitectureKit': { cryptoFramework: { createMd: () => { const hash = createHash('sha256'); return { async update({ data }) { hash.update(data); }, async digest() { return { data: hash.digest() }; } }; } } },
    './LocalWorkspaceModels': models
  });
  const store = new LocalWorkspaceStore({ filesDir: directory });
  const util = { TextEncoder: class { encodeInto(s) { return new TextEncoder().encode(s); } }, TextDecoder: class {
    constructor(encoding, options) { this.decoder = new TextDecoder(encoding, options); }
    decodeToString(bytes, options) { return this.decoder.decode(bytes, options); }
  } };
  const workspaceModels = loadEts(base + 'features/workspace/model/WorkspaceModels.ets');
  const serviceApi = loadEts(base + 'features/workspace/service/WorkspaceService.ets', {
    '@kit.ArkTS': {util}, '../model/WorkspaceModels': workspaceModels, '../../../core/workspace/WorkspaceBranches':loadEts(base + 'core/workspace/WorkspaceBranches.ets')
  });
  const {LocalWorkspaceFiles} = loadEts(base + 'features/workspace/service/LocalWorkspaceFiles.ets', {
    '@kit.ArkTS': {util}, '../../../core/files/LocalFilesRuntime': {LocalFilesRuntime: {store:()=>store}},
    '../../../core/files/LocalWorkspaceModels': models, './WorkspaceService': serviceApi
  });
  const files = new LocalWorkspaceFiles('/workspace');
  const {WorkspaceController} = loadEts(base + 'features/workspace/service/WorkspaceController.ets', {'../model/WorkspaceModels':workspaceModels});
  const service = new serviceApi.WorkspaceService(undefined, '/workspace', files);
  const controller = new WorkspaceController(service, files, ()=>true, {accepted:()=>true});
  return { io, directory, root: path.join(directory, 'local-workspace'), store, controller, files, serviceApi, WorkspaceController,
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
test('shell shares the existing workspace and serializes external changes with editor saves', async t => {
  const { store, root, files } = fixture(t);
  await store.write('input.txt', 'from editor', 'missing');
  let start, exit, changed = 0;
  const entered = new Promise(resolve => { start = resolve; });
  const hold = new Promise(resolve => { exit = resolve; });
  const dispose = store.subscribe(() => { changed++; });
  t.after(dispose);
  const shell = store.runInWorkspace(async directory => {
    assert.equal(directory, root);
    assert.equal(fs.readFileSync(path.join(directory, 'input.txt'), 'utf8'), 'from editor');
    fs.writeFileSync(path.join(directory, 'output.txt'), 'from shell');
    start();
    await hold;
  });
  await entered;
  let saved = false;
  const editor = store.write('next.txt', 'later', 'missing').then(() => { saved = true; });
  await Promise.resolve();
  assert.equal(changed, 0);
  assert.equal(saved, false);
  exit();
  await Promise.all([shell, editor]);
  assert.equal((await files.file('output.txt')).text, 'from shell');
  assert.equal(changed, 2);
});

test('inline document images use the local workspace boundary and a byte budget', async t => {
 const { root, directory, files } = fixture(t);
 const raster = Buffer.from([137,80,78,71,13,10,26,10,0,1,2]);
 fs.writeFileSync(path.join(root,'logo.png'),raster);
 fs.writeFileSync(path.join(directory,'external.png'),raster);
 fs.symlinkSync(path.join(directory,'external.png'),path.join(root,'linked.png'));
 assert.deepEqual(Buffer.from(await files.documentImage('logo.png',24)),raster);
 assert.equal(await files.documentImage('logo.png',8),undefined);
 await assert.rejects(files.documentImage('linked.png',24), /符号链接/);
 await assert.rejects(files.documentImage('../external.png',24), /路径/);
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
test('unified controller keeps the local draft when leaving or saving conflicts with an external writer', async t => {
  const {store,controller} = fixture(t);
  const doc = await store.write('draft.txt','before','missing');
  await controller.openFile('draft.txt'); await controller.beginEditing(); controller.updateFileDraft('my draft');
  controller.closeFile(); assert.equal(controller.view.edit.discardPending,true);
  controller.keepEditing(); assert.equal(controller.view.edit.text,'my draft');
  await store.write(doc.path,'another writer',doc.revision);
  await controller.saveEditing();
  assert.equal(controller.view.edit.conflict,true); assert.equal(controller.view.edit.text,'my draft');
  assert.equal((await store.read(doc.path)).content,'another writer');
});

test('empty text works when the native encoder returns undefined for an empty string', async t => {
 const {store}=fixture(t); const doc=await store.write('empty.txt','','missing');
 assert.equal(doc.revision,'sha256:e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855');
 assert.equal((await store.read('empty.txt')).content,'');
});

test('large previews stay bounded while the stored and editable document remains complete', async t => {
 const {store,controller}=fixture(t),content='line\n'.repeat(20000);
 const doc=await store.write('many-lines.txt',content,'missing');
 const preview=await store.preview(doc.path);assert.equal(preview.truncated,true);assert.equal(preview.text.split('\n').length,4000);
 await controller.openFile('many-lines.txt'); await controller.beginEditing();
 assert.equal(controller.view.edit.text,content); assert.equal((await store.preview(doc.path)).truncated,true);
});

test('the shared editor preserves local BOM, CRLF and executable mode during atomic save', async t => {
  const {store,files,root}=fixture(t);await store.write('script.sh','\ufeffecho before\r\n','missing');
  fs.chmodSync(path.join(root,'script.sh'),0o755);
  const opened=await files.read('script.sh');assert.equal(opened.text,'echo before\n');
  await files.save('script.sh',opened.revision,'echo after\n');
  assert.equal((await store.read('script.sh')).content,'\ufeffecho after\r\n');
  assert.equal(fs.statSync(path.join(root,'script.sh')).mode&0o777,0o755);
  await assert.rejects(files.save('script.sh',opened.revision,'old writer'),/已被修改/);
});
test('BOM survives native decoders that strip it regardless of ignoreBOM', async t => {
  const {store, files, root} = fixture(t, {stripDecoderBom: true});
  fs.writeFileSync(path.join(root, 'bom.txt'), '\ufeffbefore\r\n');
  const opened = await files.read('bom.txt');
  assert.equal(opened.text, 'before\n');
  await files.save('bom.txt', opened.revision, 'after\n');
  assert.deepEqual(fs.readFileSync(path.join(root, 'bom.txt')), Buffer.from('\ufeffafter\r\n'));
  fs.writeFileSync(path.join(root, 'empty-bom.txt'), '\ufeff');
  assert.equal((await store.read('empty-bom.txt')).content, '\ufeff');
});
test('binary and large UTF-8 previews stay bounded using native files', async t=>{
  const {root,files}=fixture(t);fs.writeFileSync(path.join(root,'binary'),Buffer.from([255,0,1]));
  assert.equal((await files.file('binary')).binary,true);
  fs.writeFileSync(path.join(root,'large'), '中'.repeat(100000));
  const preview=await files.file('large');assert.equal(preview.binary,false);assert.equal(preview.truncated,true);assert.equal(preview.text.includes('�'),false);
});

test('the local runtime shares native files with tools, refreshes writes using native files, and detaches on dispose',async t=>{
  const f=fixture(t),empty=class{};
  const {WorkspaceRuntime:R}=loadEts(base+'features/workspace/service/WorkspaceRuntime.ets',{
    '../../../core/ssh/SshCommandSession':{SshCommandSession:empty},'../../../core/ssh/SshExecChannel':{SshExecChannel:empty},
    '../../../core/ssh/SshCore':{},'../../../core/ssh/KnownHostsStore':{KnownHostsStore:empty},'../../../core/credentials/CredentialRuntime':{},
    './WorkspaceImageCache':{WorkspaceImageCache:class{dispose(){}}},
    './LocalWorkspaceFiles':{LocalWorkspaceFiles:class{constructor(){return f.files;}}},

    '../../../core/files/LocalFilesRuntime':{LocalFilesRuntime:{configure(){},store:()=>f.store}},
    './WorkspaceService':f.serviceApi,'./WorkspaceController':{WorkspaceController:f.WorkspaceController},
    './RemoteEditorPreferences':{RemoteEditorPreferences:empty},'./RemoteTextFileService':{RemoteTextFileService:empty},
    './RemoteFileDownload':{RemoteFileDownload:empty},'./DeviceDownloadFiles':{DeviceDownloadFiles:empty}
  });
  const handle=R.open({},undefined,'phone','/workspace');assert.equal(R.open({},undefined,'phone','/workspace'),handle);
  await handle.controller.list();await f.store.write('from-agent.txt','hello','missing');await new Promise(resolve=>setImmediate(resolve));
  assert.equal(handle.controller.view.entries[0].name,'from-agent.txt');
  await handle.controller.openFile('from-agent.txt');await handle.controller.beginEditing();handle.controller.updateFileDraft('my draft');
  await f.store.write('another.txt','outside editor','missing');await new Promise(resolve=>setImmediate(resolve));
  assert.equal(handle.controller.view.edit.text,'my draft');assert.equal(handle.controller.view.edit.standardSaveAccepted,true);
  R.dispose();await f.store.write('after-dispose.txt','new','missing');await new Promise(resolve=>setImmediate(resolve));
  assert.equal(handle.controller.view.entries.some(entry=>entry.name==='after-dispose.txt'),false);
});

test('local image previews use complete native files while tool reads stay bounded and symlinks stay blocked', async t=>{
 const {root,directory,store,files}=fixture(t),bytes=Buffer.alloc(100000,42);
 fs.writeFileSync(path.join(root,'图片 #1.PNG'),bytes);
 const image=await files.file('图片 #1.PNG',true);
 assert.equal(image.binary,true);assert.equal(image.truncated,false);assert.ok(image.imageSource.startsWith('file://'));
 assert.equal((await files.file('图片 #1.PNG')).imageSource,undefined);
 fs.symlinkSync(path.join(root,'图片 #1.PNG'),path.join(root,'alias.png'));
 await assert.rejects(store.preview('alias.png',true),{message:zh('workspace_symbolic_links_and_special_files_are_not_supported')});
 fs.writeFileSync(path.join(directory,'outside.png'),bytes);
 await assert.rejects(store.preview('../outside.png',true));
 const svg='<svg xmlns="http://www.w3.org/2000/svg"><text>你好</text></svg>';
 fs.writeFileSync(path.join(root,'icon.svg'),svg);
 const vector=await files.file('icon.svg',true);assert.equal(vector.text,svg);assert.equal(vector.binary,false);assert.ok(vector.imageSource);
 fs.truncateSync(path.join(root,'图片 #1.PNG'),16*1024*1024+1);
 assert.equal((await files.file('图片 #1.PNG',true)).imageSource,undefined);
});
test('preview mode survives a same-file refresh and subscriptions but resets for a new file', async t=>{
 const {store,controller}=fixture(t);await store.write('one.md','# One','missing');await store.write('two.md','# Two','missing');
 await controller.openFile('one.md');assert.equal(controller.view.fileSource,false);
 controller.toggleFileSource();await controller.openFile('one.md');assert.equal(controller.view.fileSource,true);
 let copied;const unsubscribe=controller.subscribe(view=>{copied=view;});assert.equal(copied.fileSource,true);unsubscribe();
 await controller.openFile('two.md');assert.equal(controller.view.fileSource,false);
});

test('remote image cache clears stale previews, replaces only its own file and cleans up failed writes', t=>{
 const f=fixture(t),cacheDir=path.join(f.directory,'workspace-previews');fs.mkdirSync(cacheDir);
 fs.writeFileSync(path.join(cacheDir,'image-stale.png'),'stale');
 const {WorkspaceImageCache}=loadEts(base+'features/workspace/service/WorkspaceImageCache.ets',{
  '@kit.CoreFileKit':{fileIo:f.io,fileUri:{getUriFromPath:name=>'file://'+name}},
  '@kit.ArkTS':{util:{generateRandomUUID:()=>randomUUID()}}
 });
 const a=new WorkspaceImageCache({cacheDir:f.directory}),b=new WorkspaceImageCache({cacheDir:f.directory});
 const first=a.write('one.png',new Uint8Array([1,2,3])).slice(7);
 assert.equal(fs.existsSync(path.join(cacheDir,'image-stale.png')),false);assert.deepEqual(fs.readFileSync(first),Buffer.from([1,2,3]));
 const second=b.write('two.gif',new Uint8Array([4])).slice(7);
 const third=a.write('next.svg',new Uint8Array([5])).slice(7);
 assert.equal(fs.existsSync(first),false);assert.equal(fs.existsSync(second),true);
 f.failWrite();assert.throws(()=>a.write('bad.png',new Uint8Array([6])),/disk full/);
 assert.equal(fs.readdirSync(cacheDir).length,2);assert.equal(fs.existsSync(third),true);
 a.dispose();assert.equal(fs.existsSync(third),false);assert.equal(fs.existsSync(second),true);
 assert.throws(()=>a.write('late.png',new Uint8Array([7])),{message:zh('workspace_remote_read_cancelled_try_again')});
 b.dispose();assert.deepEqual(fs.readdirSync(cacheDir),[]);
});
