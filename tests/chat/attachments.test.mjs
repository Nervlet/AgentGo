import assert from 'node:assert/strict';
import { test } from 'node:test';
import { mkdtemp, readFile, readdir, rm, stat } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join, basename } from 'node:path';
import { spawn } from 'node:child_process';
import { randomBytes } from 'node:crypto';
import { loadEts } from '../helpers/ets-loader.mjs';

const model = loadEts('entry/src/main/ets/core/workspace/TaskAttachment.ets');
const shell = loadEts('entry/src/main/ets/features/workspace/service/RemoteWorkspaceService.ets', {
  '@kit.ArkTS': { util: {} },
  '../../../core/workspace/WorkspaceBranches': loadEts('entry/src/main/ets/core/workspace/WorkspaceBranches.ets'),
  '../model/RemoteWorkspaceModels': loadEts('entry/src/main/ets/features/workspace/model/RemoteWorkspaceModels.ets')
});
const { transferAttachment } = loadEts('entry/src/main/ets/features/chat/service/AttachmentTransfer.ets', {
  '@kit.ArkTS': { util: { Base64Helper: class { encodeToStringSync(bytes) { return Buffer.from(bytes).toString('base64'); } } } },
  '../../../core/workspace/TaskAttachment': model,
  '../../workspace/service/RemoteWorkspaceService': shell
});
const attachment = (overrides = {}) => ({ id: '11111111-1111-4111-a111-111111111111',
  name: '报告.txt', size: 3, target: 'test-machine', transferred: 3, status: 'ready', remotePath: '/home/test/.nervlet-attachments/upload.123/报告.txt', error: '', ...overrides });
const plain = value => JSON.parse(JSON.stringify(value));

test('history images become fresh ready chips with unchanged paths, MIME types and workspace ownership', () => {
  const host = { id: 'host', hostname: 'SERVER.EXAMPLE', port: 22, username: 'user' };
  const longName = '图'.repeat(300) + '.png'; let ids = 0;
  const images = [{ path: '/repo/' + longName, mimeType: 'image/png' }, { path: '/repo/', mimeType: 'image/webp' }];
  const chips = plain(model.attachmentsFromHistoryImages(images, host, '~/repo', () => 'new-' + ++ids));
  assert.deepEqual(chips, [{ id: 'new-1', name: longName.slice(0, 255), size: 0, transferred: 0, remotePath: images[0].path,
    mimeType: 'image/png', target: model.attachmentTarget(host, '~/repo'), status: 'ready', error: '' },
    { id: 'new-2', name: '图片', size: 0, transferred: 0, remotePath: images[1].path,
      mimeType: 'image/webp', target: model.attachmentTarget(host, '~/repo'), status: 'ready', error: '' }]);
  assert.equal(ids, 2); assert.equal(images[0].path, '/repo/' + longName);
  assert.equal(model.attachmentsFromHistoryImages(undefined, host, '/repo', () => ++ids).length, 0);
  assert.equal(model.attachmentsFromHistoryImages([], host, '/repo', () => ++ids).length, 0);
  assert.equal(model.attachmentsFromHistoryImages(images, undefined, '/repo', () => ++ids).length, 0);
  assert.equal(ids, 2, 'missing images or host never allocate attachment identities');
});

async function remote(t) {
  const home = await mkdtemp(join(tmpdir(), 'nervlet-file-transfer-'));
  t.after(() => rm(home, { recursive: true, force: true }));
  const commands = [];
  const runner = { run(command) {
    commands.push(command);
    return new Promise((resolve, reject) => {
      const child = spawn('/bin/sh', [], { env: { ...process.env, HOME: home } });
      const out = [], err = [];
      child.stdout.on('data', value => out.push(value)); child.stderr.on('data', value => err.push(value));
      child.on('error', reject); child.on('close', exitCode => resolve({ exitCode,
        stdout: Buffer.concat(out).toString(), stderr: Buffer.concat(err).toString() }));
      child.stdin.end(command);
    });
  } };
  return { home, runner, commands };
}

test('binary upload preserves bytes, Unicode and shell metacharacters, and isolates duplicate names', async t => {
  const h = await remote(t); const bytes = randomBytes(600001); const progress = [];
  const file = attachment({ name: "报告 '$(touch injected)' `whoami`.bin", size: bytes.length });
  const read = async (offset, length) => bytes.subarray(offset, offset + Math.min(length, 100001));
  const path = await transferAttachment(h.runner, file, read, value => progress.push(value), () => false);
  assert.deepEqual(await readFile(path), bytes); assert.equal(basename(path), file.name);
  assert.equal((await stat(path)).mode & 0o777, 0o600);
  assert.equal((await stat(join(h.home, '.nervlet-attachments'))).mode & 0o777, 0o700);
  assert.equal(progress.at(-1), bytes.length); assert.ok(progress.every((n, i) => !i || n >= progress[i - 1]));
  const second = await transferAttachment(h.runner, file, read, () => {}, () => false);
  assert.notEqual(second, path); assert.deepEqual(await readFile(path), bytes);
  assert.deepEqual((await readdir(h.home)).sort(), ['.nervlet-attachments']);
});

test('empty files upload successfully, while an incomplete source never publishes a final file', async t => {
  const h = await remote(t);
  const path = await transferAttachment(h.runner, attachment({ size: 0 }), async () => { throw Error('must not read'); }, () => {}, () => false);
  assert.equal((await stat(path)).size, 0);
  const existing = await readdir(join(h.home, '.nervlet-attachments'));
  await assert.rejects(transferAttachment(h.runner, attachment(), async () => new Uint8Array(), () => {}, () => false), /读取不完整/);
  assert.deepEqual(await readdir(join(h.home, '.nervlet-attachments')), existing);
});

test('cancellation after a local read stops before remote append and does not reconnect for cleanup', async t => {
  const h = await remote(t); let cancelled = false;
  await assert.rejects(transferAttachment(h.runner, attachment(), async () => { cancelled = true; return new Uint8Array(3); },
    () => {}, () => cancelled), /取消/);
  assert.equal(h.commands.length, 2);
  const dirs = await readdir(join(h.home, '.nervlet-attachments'));
  assert.deepEqual(await readdir(join(h.home, '.nervlet-attachments', dirs[0])), ['.partial']);
});

test('remote failure does not report completion, and oversize or unsafe names run no commands', async t => {
  const h = await remote(t); const run = h.runner.run; let progress = 0;
  h.runner.run = command => command.includes('base64 -d >>') ? Promise.resolve({ exitCode: 1, stdout: '', stderr: 'disk full' }) : run(command);
  await assert.rejects(transferAttachment(h.runner, attachment(), async () => new Uint8Array(3), () => progress++, () => false), /写入失败/);
  assert.equal(progress, 0); assert.deepEqual(await readdir(join(h.home, '.nervlet-attachments')), []);
  const count = h.commands.length;
  for (const file of [attachment({ size: model.MAX_ATTACHMENT_SIZE + 1 }), attachment({ name: '../file' })])
    await assert.rejects(transferAttachment(h.runner, file, async () => new Uint8Array(), () => {}, () => false));
  assert.equal(h.commands.length, count);
});

test('prompts reference only uploaded files and permit file-only messages', () => {
  const file = attachment(); const prompt = model.attachmentPrompt('', [file]);
  assert.match(prompt, /^Please review the files I attached/); assert.ok(prompt.includes(file.remotePath));
  assert.equal(model.attachmentPrompt('  hello  '), 'hello');
  for (const status of ['error', 'uploading']) assert.throws(() => model.attachmentPrompt('hello', [attachment({ status })]), /上传/);
});

test('acknowledgement removes only accepted attachments and preserves text typed during a send', () => {
  const first = attachment(); const next = attachment({ id: '22222222-2222-4222-a222-222222222222', remotePath: '/home/test/new' });
  const accepted = model.attachmentPrompt('first question', [first]);
  const result = model.acceptAttachmentPrompt('next question', [first, next], accepted);
  assert.equal(result.draft, 'next question'); assert.deepEqual(plain(result.attachments), [next]);
  assert.equal(model.acceptAttachmentPrompt('first question', [first, next], accepted).draft, '');
  assert.deepEqual(plain(model.acceptAttachmentPrompt('next question', [next], accepted).attachments), [next]);
  assert.equal(model.acceptAttachmentPrompt('file mention', [first], 'file mention ' + first.remotePath).attachments.length, 1);
});

test('persisted uploading files become retryable and attachment identifiers cannot escape the local cache', () => {
  assert.equal(model.copyAttachment(attachment({ status: 'uploading' }), true).status, 'error');
  assert.equal(model.copyAttachment(attachment(), true).status, 'ready');
  assert.equal(model.validAttachment(attachment()), true);
  for (const patch of [{ id: '../private' }, { remotePath: 'relative' }, { remotePath: '/path\nnext' }, { size: -1 }])
    assert.equal(model.validAttachment(attachment(patch)), false);
});
