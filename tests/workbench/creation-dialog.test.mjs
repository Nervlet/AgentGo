import assert from 'node:assert/strict';
import { test } from 'node:test';
import { readFileSync } from 'node:fs';
import { createRequire } from 'node:module';
import { runInNewContext } from 'node:vm';
import { loadEts } from '../helpers/ets-loader.mjs';

const { creationDialogSize } = loadEts('entry/src/main/ets/shared/model/CreationDialogLayout.ets');
const model = loadEts('entry/src/main/ets/core/workspace/WorkbenchModels.ets');
const editorStatus = loadEts('entry/src/main/ets/shared/model/EditorStatus.ets');

test('creation dialogs fit compact, unfolded and keyboard-reduced windows without inheriting the navigation width', () => {
  for (const width of [280, 390, 665, 792, 940, 1400]) {
    for (const height of [240, 400, 680, 900]) {
      for (const project of [false, true]) {
        const size = creationDialogSize(width, height, project);
        assert.ok(size.width <= width - 24 && size.width >= Math.min(256, width - 24));
        assert.ok(size.height <= height - 24 && size.height > 0);
        if (width >= 600) assert.ok(size.width >= 440);
      }
    }
  }
  assert.ok(creationDialogSize(940, 800, true).width > creationDialogSize(940, 800, false).width);
});

const require = createRequire(import.meta.url);
const ts = require('/Applications/DevEco-Studio.app/Contents/tools/hvigor/hvigor/node_modules/typescript/lib/typescript.js');
const source = readFileSync(new URL('../../entry/src/main/ets/features/projects/components/ProjectEditor.ets', import.meta.url), 'utf8');
const logic = source.replace(/^  @Builder\b[\s\S]*?^  }\r?$/gm, '')
  .replace(/^  build\(\) \{[\s\S]*?^  }\r?$/gm, '')
  .replace(/@(Watch|StorageProp)\([^\r\n)]*\)[ \t]*/g, '')
  .replace(/@(Component|Prop|State)\b[ \t]*/g, '')
  .replace(/export struct ProjectEditor\s*\{/, 'export class ProjectEditor {');
const compiled = ts.transpileModule(logic, { compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2020 } });

function editor() {
  const module = { exports: {} };
  runInNewContext(compiled.outputText, { exports: module.exports, require(name) {
    if (name === '../../../core/workspace/WorkbenchModels') return model;
    if (name === '../../../core/workspace/Onboarding') return loadEts('entry/src/main/ets/core/workspace/Onboarding.ets', { './WorkbenchModels': model });
    if (name === '../../../shared/model/EditorStatus') return editorStatus;
    throw Error('Unexpected dependency ' + name);
  } });
  const view = new module.exports.ProjectEditor();
  const saved = [], validation = [];
  view.project = model.newProject('新项目');
  view.hosts = [{ id: 'host', name: 'Dev', hostname: 'dev.local', port: 22, username: 'dev', authentication: 'privateKey' }];
  view.onSave = value => saved.push(JSON.parse(JSON.stringify(value)));
  view.onValidationError = () => validation.push(view.error);
  view.getUIContext = () => ({ getFocusController: () => ({ clearFocus() {} }) });
  view.aboutToAppear();
  return { view, saved, validation };
}

test('fixed dialog footer submits the live project draft once and validates it through the existing editor', () => {
  const h = editor();
  h.view.saveRequested(); assert.equal(h.saved.length, 0);
  h.view.name = ''; h.view.saveRequest = 1; h.view.saveRequested();
  assert.equal(h.saved.length, 0); assert.match(h.validation[0], /项目名称/);
  h.view.name = 'Dialog project'; h.view.directory = '~/dialog-project';
  h.view.saveRequest = 2; h.view.saveRequested();
  assert.equal(h.saved.length, 1); assert.equal(h.saved[0].name, 'Dialog project');
  assert.equal(h.saved[0].locations[0].directory, '~/dialog-project');
  h.view.saving = true; h.view.saveRequest = 3; h.view.saveRequested();
  assert.equal(h.saved.length, 1);
});

test('resizing a project dialog keeps edited fields and pending discard confirmation', () => {
  const h = editor();
  h.view.name = 'Unfinished'; h.view.directory = '~/unsaved';
  h.view.leaveRequest = 1; h.view.requestLeave();
  assert.equal(h.view.leaveConfirm, true);
  for (const compact of [true, false, true]) {
    h.view.compact = compact; h.view.loadProject();
    assert.equal(h.view.name, 'Unfinished'); assert.equal(h.view.directory, '~/unsaved');
    assert.equal(h.view.leaveConfirm, true);
  }
  assert.equal(h.saved.length, 0);
});

test('new project requires a connection and directory while a saved project cannot change execution address', () => {
  const h = editor();
  h.view.save(); assert.equal(h.saved.length, 0); assert.match(h.view.error, /工作目录/);
  h.view.directory = '~/one'; h.view.hostId = 'missing'; h.view.save();
  assert.equal(h.saved.length, 0); assert.match(h.view.error, /SSH/);
  h.view.hostId = 'host'; h.view.save(); assert.equal(h.saved.length, 1);
  h.view.project = h.saved[0]; h.view.loadProject();
  h.view.name = 'Renamed'; h.view.save(); assert.equal(h.saved.length, 2);
  assert.equal(h.saved[1].locations[0].directory, '~/one');
  h.view.directory = '~/two'; h.view.save(); assert.equal(h.saved.length, 2); assert.match(h.view.error, /新建项目/);
  h.view.directory = '~/one'; h.view.hostId = 'other'; h.view.save(); assert.equal(h.saved.length, 2);
});

test('changing only the selected host is a dirty draft and resizing preserves it', () => {
  const h = editor(); h.view.hostId = 'second';
  assert.equal(h.view.editorStatus().dirty, true);
  h.view.compact = true; h.view.loadProject(); assert.equal(h.view.hostId, 'second');
  h.view.leaveRequest = 1; h.view.requestLeave(); assert.equal(h.view.leaveConfirm, true);
  h.view.save(); assert.equal(h.saved.length, 0);
});

test('machine-scoped project creation presets the requested host and keeps it across width changes', () => {
  const h = editor(); const second = { ...h.view.hosts[0], id: 'second', name: 'Linux' };
  h.view.hosts.push(second); h.view.initialHostId = second.id;
  h.view.project = model.newProject('Linux project'); h.view.loadProject();
  assert.equal(h.view.hostId, second.id); h.view.directory = '~/linux-project';
  h.view.compact = true; h.view.loadProject(); assert.equal(h.view.hostId, second.id);
  h.view.save(); assert.equal(h.saved[0].locations[0].hostId, second.id);
});


function voiceDialog() {
  const source = readFileSync(new URL('../../entry/src/main/ets/features/chat/components/VoiceInputDialog.ets', import.meta.url), 'utf8');
  const logic = source.replace(/^  build\(\) \{[\s\S]*?^  }\r?$/gm, '')
    .replace(/@StorageProp\([^\r\n)]*\)[ \t]*/g, '')
    .replace(/@(Component|Prop|State)\b[ \t]*/g, '')
    .replace('export struct VoiceInputDialog', 'export class VoiceInputDialog');
  const code = ts.transpileModule(logic, { compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2020 } }).outputText;
  const calls = { starts: [], cancels: 0, texts: [], completed: 0 };
  const timers = new Map(); let nextId = 0;
  class VoiceInputService {
    async start(onText, onStatus) { calls.starts.push({ onText, onStatus }); }
    async cancel() { calls.cancels++; calls.starts.at(-1)?.onStatus('已取消'); }
    async finish() {}
  }
  const module = { exports: {} };
  runInNewContext(code, { exports: module.exports, Scroller: class {},
    setInterval(fn) { timers.set(++nextId, fn); return nextId; }, clearInterval(id) { timers.delete(id); },
    require(name) {
      assert.equal(name, '../service/VoiceInputService'); return { VoiceInputService };
    }
  });
  const view = new module.exports.VoiceInputDialog();
  view.taskId = 'voice-task'; view.getUIContext = () => ({ getHostContext: () => ({}) });
  view.onText = (id, text) => calls.texts.push([id, text]);
  view.onCompleted = () => calls.completed++;
  return { view, calls, timers };
}

test('folding a live voice dialog preserves its recognizer, timer and originating task', async () => {
  const h = voiceDialog(); h.view.aboutToAppear();
  assert.equal(h.calls.starts.length, 1); h.calls.starts[0].onStatus('正在聆听');
  for (const width of [390, 940, 390]) { h.view.viewportWidth = width; for (const timer of h.timers.values()) timer(); }
  assert.equal(h.calls.starts.length, 1); assert.equal(h.view.voiceSeconds, 3);
  h.calls.starts[0].onText('transcribed'); h.calls.starts[0].onStatus('结束');
  assert.deepEqual(h.calls.texts, [['voice-task', 'transcribed']]); assert.equal(h.calls.completed, 1);
  assert.equal(h.timers.size, 0); assert.equal(h.view.voiceBusy, false);
  h.view.aboutToDisappear(); assert.equal(h.calls.cancels, 1);
});

test('closing a preparing voice dialog cancels capture and fences late recognition/status callbacks', async () => {
  const h = voiceDialog(); h.view.aboutToAppear(); const old = h.calls.starts[0];
  h.view.aboutToDisappear(); old.onStatus('正在聆听'); old.onText('late text'); old.onStatus('结束');
  assert.equal(h.calls.cancels, 1); assert.deepEqual(h.calls.texts, []);
  assert.equal(h.calls.completed, 0); assert.equal(h.timers.size, 0);
});

test('voice retry starts a fresh capture while ignoring callbacks from the failed attempt', async () => {
  const h = voiceDialog(); h.view.aboutToAppear(); const old = h.calls.starts[0];
  old.onStatus('识别失败：暂时不可用'); assert.equal(h.view.voiceBusy, false);
  await h.view.startVoice(); assert.equal(h.calls.starts.length, 2);
  old.onText('obsolete'); old.onStatus('结束'); assert.deepEqual(h.calls.texts, []); assert.equal(h.calls.completed, 0);
  h.calls.starts[1].onText('current'); assert.deepEqual(h.calls.texts, [['voice-task', 'current']]);
  h.view.aboutToDisappear();
});


test('directory selection is an unsaved editor subpage preserved across resizing', () => {
  const h = editor(); h.view.name = 'My project'; h.view.directory = '/old'; h.view.openDirectoryPicker();
  h.view.pickedDirectory = '/new folder';
  for (const width of [320, 680, 320]) {
    h.view.compact = width < 360; h.view.loadProject();
    assert.equal(h.view.directoryPickerOpen, true); assert.equal(h.view.pickedDirectory, '/new folder');
  }
  h.view.save(); assert.equal(h.saved.length, 0); h.view.useDirectory();
  assert.equal(h.view.directory, '/new folder'); assert.equal(h.view.name, 'My project'); assert.equal(h.view.directoryPickerOpen, false);
  h.view.save(); assert.equal(h.saved[0].locations[0].directory, '/new folder');
});

test('canceling directory browsing keeps the old binding; changing machines clears it', () => {
  const h = editor(); h.view.directory = '/old'; h.view.openDirectoryPicker(); h.view.pickedDirectory = '/other';
  h.view.closeDirectoryPicker(); assert.equal(h.view.directory, '/old');
  h.view.selectHost({ ...h.view.hosts[0], id: 'other' }); assert.equal(h.view.directory, '');
  h.view.save(); assert.equal(h.saved.length, 0);
});

test('empty directory selection cannot be confirmed and default project name follows the chosen folder', () => {
  const h = editor(); h.view.openDirectoryPicker(); h.view.useDirectory(); assert.equal(h.view.directoryPickerOpen, true);
  h.view.pickedDirectory = '/home/dev/my project'; h.view.useDirectory(); assert.equal(h.view.name, 'my project');
  assert.equal(h.saved.length, 0);
});

test('directory picker gets more usable space without exceeding folded and keyboard-reduced windows', () => {
  for (const width of [280, 400, 940]) for (const height of [240, 600]) {
    const size = creationDialogSize(width, height, true, true);
    assert.ok(size.width <= width - 24); assert.ok(size.height <= height - 24); assert.ok(size.height - 120 > 0);
  }
  assert.equal(creationDialogSize(940, 800, true, true).width, 720);
});
