import { test } from 'node:test';
import assert from 'node:assert/strict';
import { loadEts } from '../helpers/ets-loader.mjs';

const directory = "/sandbox/app's files/local-workspace";
const plain = value => JSON.parse(JSON.stringify(value));
function fixture({ type = '2in1', version = 260001, grant = 0, supported = true, running = false, events = [], failure = undefined } = {}) {
  const calls = [];
  const finished = { sessionId: 'shell-session', status: 'completed', result: { exitCode: 7, outputText: 'x'.repeat(12500), errorText: 'detail' } };
  const cli = {
    async start(command, policy, timeout, callback) {
      calls.push(['exec', command, plain({ policy, timeout })]);
      if (events.length) setTimeout(() => { for (const event of events) callback(...event); }, 0);
      return running ? { sessionId: 'shell-session', status: 'running' } : finished;
    },
    async clear(id) { calls.push(['clear', id]); if (failure) throw failure; }
  };
  const { LocalWorkspaceShell } = loadEts('entry/src/main/ets/core/files/LocalWorkspaceShell.ets', {
    '@kit.AbilityKit': {
      bundleManager: { BundleFlag: { GET_BUNDLE_INFO_WITH_APPLICATION: 1 }, getBundleInfoForSelfSync: () => ({ appInfo: { accessTokenId: 42 } }) },
      abilityAccessCtrl: { GrantStatus: { PERMISSION_GRANTED: 0 }, createAtManager: () => ({ checkAccessTokenSync(token, permission) {
        assert.equal(token, 42); assert.equal(permission, 'ohos.permission.EXEC_PUBLIC_CLI_TOOL'); return grant;
      } }) }
    },
    '@kit.BasicServicesKit': { deviceInfo: { deviceType: type, distributionOSApiVersion: version } },
    './LocalWorkspaceCli': { LocalWorkspaceCli: class {
      constructor() { calls.push(['load']); }
      start(...args) { return cli.start(...args); }
      clear(id) { return cli.clear(id); }
    } },
    './LocalFilesRuntime': { LocalFilesRuntime: { store: () => ({ runInWorkspace: async operation => operation(directory) }) } }
  }, { canIUse: () => supported, setTimeout: callback => setTimeout(callback, 0) });
  return { shell: new LocalWorkspaceShell(), calls };
}

test('unsupported devices and permission denials do not load the CLI module', async () => {
  for (const args of [{ type: 'phone' }, { type: 'tablet' }, { version: 260000 }, { grant: -1 }, { supported: false }]) {
    const { shell, calls } = fixture(args);
    assert.equal(shell.available(), false);
    await assert.rejects(shell.execute({ command: 'pwd' }, () => true), /不支持/);
    assert.deepEqual(calls, []);
  }
});

test('only the app-owned workspace is mounted; options cannot be supplied by the caller', async () => {
  const { shell, calls } = fixture();
  for (const args of [{ command: 'pwd', directory: '/' }, { command: 'pwd', policy: '{}' },
    { command: 'pwd', timeoutSeconds: 61 }, { command: '' }, { command: 'x\0y' }]) {
    await assert.rejects(shell.execute(args, () => true), /请输入命令/);
  }
  assert.deepEqual(calls, []);
  const result = JSON.parse(await shell.execute({ command: 'pwd', timeoutSeconds: 5 }, () => true));
  assert.deepEqual(calls, [['load'], ['exec', "cd '/sandbox/app'\\''s files/local-workspace' || exit 125\npwd",
    { policy: JSON.stringify({ mounts: [{ source: directory, mode: 'rw' }] }), timeout: 7 }]]);
  assert.equal(result.stdout.length, 12000);
  assert.equal(result.stderr, 'detail');
  assert.equal(result.truncated, true);
  assert.equal(result.exitCode, 7);
});

test('a yielded command collects bounded events without looking up a removed session', async () => {
  const { shell, calls } = fixture({ running: true, events: [
    ['stdout', 'out:'], ['stdout', 'x'.repeat(12500)], ['stdout', 'discarded'], ['stderr', 'detail'], ['exit', '']
  ] });
  const result = JSON.parse(await shell.execute({ command: 'pwd' }, () => true));
  assert.equal(result.status, 'exited');
  assert.equal(result.exitCode, null);
  assert.equal(result.stdout.length, 12000);
  assert.ok(result.stdout.startsWith('out:'));
  assert.equal(result.stderr, 'detail');
  assert.equal(result.truncated, true);
  assert.deepEqual(calls.map(([kind]) => kind), ['load', 'exec']);
});

test('stopping an in-flight call clears only the created CLI session', async () => {
  const { shell, calls } = fixture({ running: true });
  await assert.rejects(shell.execute({ command: 'sleep 5' }, () => !calls.some(([kind]) => kind === 'exec')), /命令已停止/);
  assert.deepEqual(calls.map(([kind]) => kind), ['load', 'exec', 'clear']);
  assert.deepEqual(calls.at(-1), ['clear', 'shell-session']);
  for (const [code, message] of [[35600032, /命令已停止/], [201, /未能确认/]]) {
    const run = fixture({ running: true, failure: { code } });
    await assert.rejects(run.shell.execute({ command: 'sleep 5' }, () => run.calls.length < 2), message);
  }
});

test('the command deadline stops a yielded session', async () => {
  const { shell, calls } = fixture({ running: true });
  await assert.rejects(shell.execute({ command: 'sleep 5', timeoutSeconds: 1 }, () => true), /命令执行超时/);
  assert.deepEqual(calls.map(([kind]) => kind), ['load', 'exec', 'clear']);
});
