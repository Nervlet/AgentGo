import { zh } from '../helpers/localization.mjs';
import assert from 'node:assert/strict';
import { test } from 'node:test';
import { loadEts } from '../helpers/ets-loader.mjs';
import { model, source, plain, settleCommands, fixture, harness, agentViewFixture, uploadFixture, startedRecentFixture, sendSortFixture, orderedSidebarTasks } from '../helpers/workbench-harness.mjs';

test('file picker and upload remain bound to the original conversation through navigation and fold changes', async () => {
  const h = harness(); const u = uploadFixture(h, { pauseSelection: true });
  const adding = h.index.addAttachments();
  h.index.selectedTaskId = u.state.tasks.find(task => task.id !== u.origin.id).id;
  h.index.updateViewportWidth(400); h.index.updateViewportWidth(940);
  u.select(['file://sample']);
  while (!u.calls.uploads.length) await new Promise(resolve => setImmediate(resolve));
  assert.equal(h.index.task().attachments, undefined);
  h.index.setDraft('other conversation'); u.finish(); await adding;
  const original = h.index.tasks.find(task => task.id === u.origin.id);
  assert.equal(original.attachments[0].status, 'ready'); assert.equal(original.attachments[0].remotePath, '/remote/files/sample.txt');
  assert.equal(h.index.task().draft, 'other conversation'); assert.equal(h.index.task().attachments, undefined);
  assert.equal(u.calls.closes, 1);
});

test('removing an uploading file prevents late progress or completion from restoring it', async () => {
  const h = harness(); const u = uploadFixture(h); const adding = h.index.addAttachments();
  while (!u.calls.uploads.length) await new Promise(resolve => setImmediate(resolve));
  h.index.removeAttachment(u.file.id); u.finish(); await adding;
  assert.deepEqual(plain(h.index.task().attachments), []); assert.deepEqual(u.calls.removed, [u.file.id]);
});

test('background interruption makes uploads retryable without closing workspace or Agent sessions', async () => {
  const h = harness(); const u = uploadFixture(h); const adding = h.index.addAttachments();
  while (!u.calls.uploads.length) await new Promise(resolve => setImmediate(resolve));
  h.index.workbenchForeground = false; h.index.onForegroundChanged(); await adding;
  assert.equal(h.index.task().attachments[0].status, 'error'); assert.equal(h.index.uploads.busy, false);
  assert.deepEqual(h.calls.agentDisconnects, []); assert.deepEqual(h.calls.closes, []);
});

test('changing a saved machine during upload rejects late completion instead of associating an old path', async () => {
  const h = harness(); const u = uploadFixture(h); const adding = h.index.addAttachments();
  while (!u.calls.uploads.length) await new Promise(resolve => setImmediate(resolve));
  h.index.hosts = h.index.hosts.map(host => ({ ...host, hostname: 'another-machine.local' }));
  u.finish(); await adding; assert.equal(h.index.task().attachments[0].status, 'error');
  assert.equal(h.index.task().attachments[0].remotePath, '');
});

test('photo selection carries vision metadata to the original task through navigation', async () => {
  const h = harness(); const u = uploadFixture(h, { pauseSelection: true });
  const service = h.index.uploads.service; let strict;
  service.selectImages = service.select;
  service.prepare = async (_uri, _target, imagesOnly) => { strict = imagesOnly; return { ...u.file, name: 'photo.png', mimeType: 'image/png' }; };
  const adding = h.index.addAttachments(true);
  h.index.selectedTaskId = u.state.tasks.find(task => task.id !== u.origin.id).id;
  h.index.updateViewportWidth(400); u.select(['photo://selected']);
  while (!u.calls.uploads.length) await new Promise(resolve => setImmediate(resolve));
  u.finish(); await adding;
  assert.equal(strict, true); assert.equal(h.index.task().attachments, undefined);
  const original = h.index.tasks.find(task => task.id === u.origin.id);
  assert.equal(original.attachments[0].mimeType, 'image/png'); assert.equal(original.attachments[0].status, 'ready');
});

test('combined photo limit rejects the new photo before upload and preserves existing attachments', async () => {
  const h = harness(); const u = uploadFixture(h); const service = h.index.uploads.service;
  const large = 20 * 1024 * 1024;
  h.index.task().attachments = [{ ...u.file, id: '22222222-2222-4222-a222-222222222222', size: large, transferred: large,
    status: 'ready', mimeType: 'image/png', remotePath: '/remote/existing.png' }];
  service.selectImages = service.select;
  service.prepare = async () => ({ ...u.file, size: large, name: 'large.png', mimeType: 'image/png' });
  await h.index.addAttachments(true);
  assert.equal(h.index.task().attachments.length, 1); assert.deepEqual(u.calls.uploads, []);
  assert.deepEqual(u.calls.removed, [u.file.id]); assert.match(h.calls.toasts.at(-1), /32 MB/);
});

test('restored queued images preserve draft text, use the task location and deduplicate references', () => {
  const h = harness(); h.open(); const task = h.index.task(); task.draft = 'Existing draft';
  const image = { path: '/remote/photo.png', mimeType: 'image/png' };
  const prompt = 'Describe this image\n\nUploaded files (absolute paths on the current machine):\n' + JSON.stringify({ name: 'photo.png', path: image.path });
  const entry = { requestId: 'cancelled-image', status: 'cancelled', prompt, images: [image] };
  h.index.restoreQueuedImages(entry);
  assert.equal(h.index.task().draft, 'Existing draft\n\nDescribe this image');
  assert.equal(h.index.task().attachments.length, 1);
  assert.equal(h.index.task().attachments[0].mimeType, image.mimeType);
  assert.equal(h.index.task().attachments[0].status, 'ready');
  const target = loadEts('entry/src/main/ets/core/workspace/TaskAttachment.ets').attachmentTarget(h.index.host(), task.directory);
  assert.equal(h.index.task().attachments[0].target, target);
  h.index.restoreQueuedImages(entry); assert.equal(h.index.task().attachments.length, 1);
  assert.deepEqual(h.calls.agentSends, []);
});

test('restoring too many queued images keeps the whole current draft unchanged', () => {
  const h = harness(); h.open(); h.index.task().draft = 'Keep me';
  h.index.task().attachments = Array.from({ length: 10 }, (_, i) => ({ id: 'existing-' + i, remotePath: '/existing/' + i }));
  const before = plain(h.index.task());
  h.index.restoreQueuedImages({ prompt: 'New request', images: [{ path: '/new.png', mimeType: 'image/png' }] });
  assert.deepEqual(plain(h.index.task()), before); assert.match(h.calls.toasts.at(-1), /10/);
});
