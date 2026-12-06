import assert from 'node:assert/strict';
import { fork, spawnSync } from 'node:child_process';
import fs from 'node:fs';
import { once } from 'node:events';
import os from 'node:os';
import path from 'node:path';
import { test } from 'node:test';
import { acquireDaemonLock } from '../src/daemon-lock.mjs';
import { remoteEnvironment } from '../src/environment.mjs';

test('OpenHarmony isolates Runtime data and resources from the shared home and from the other product', () => {
  assert.deepEqual(remoteEnvironment('dev', '/storage/Users/currentUser', 'openharmony'), {
    name: 'dev', root: '/data/storage/el2/base/files/.agentgo-dev',
    dataDir: '/data/storage/el2/base/files/.agentgo-dev/remote/data',
    resourceHome: '/data/storage/el2/base/files/.agentgo-dev',
  });
  assert.equal(remoteEnvironment('stable', '/share', 'openharmony').resourceHome, '/data/storage/el2/base/files/.agentgo');
  assert.equal(remoteEnvironment('stable', '/share', 'linux').resourceHome, '/share');
});

test('the OpenHarmony SQLite lock is owner-only, exclusive across processes, and releasable', t => {
  const data = fs.mkdtempSync(path.join(os.tmpdir(), 'ag-sqlite-lock-'));
  t.after(() => fs.rmSync(data, {recursive:true, force:true}));
  const script = `import {acquireDaemonLock} from ${JSON.stringify(new URL('../src/daemon-lock.mjs', import.meta.url).href)};
    const unlock=acquireDaemonLock({data:process.argv[1]},'openharmony'); if (unlock) unlock(); else process.exit(17);`;
  const probe = () => spawnSync(process.execPath, ['--input-type=module', '-e', script, data], {encoding:'utf8', timeout:5000});
  const paths = { data, lock: path.join(data, 'should-not-exist') };
  const unlock = acquireDaemonLock(paths,'openharmony');
  try {
    assert.equal(fs.statSync(path.join(data,'daemon-lock.sqlite3')).mode & 0o777, 0o600);
    assert.equal(probe().status,17);
    assert.equal(acquireDaemonLock(paths,'openharmony'),undefined);
    assert.equal(probe().status,17,'a same-process contender must not drop the cross-process lock');
    assert.equal(fs.existsSync(paths.lock),false);
  } finally { unlock(); }
  assert.equal(probe().status,0);
});

test('a killed OpenHarmony daemon releases its SQLite lock without stale PID handling', async t => {
  const data = fs.mkdtempSync(path.join(os.tmpdir(), 'ag-sqlite-lock-'));
  t.after(() => fs.rmSync(data, {recursive:true, force:true}));
  const childFile = path.join(data,'owner.mjs');
  fs.writeFileSync(childFile,`import {acquireDaemonLock} from ${JSON.stringify(new URL('../src/daemon-lock.mjs', import.meta.url).href)};
    const unlock=acquireDaemonLock({data:process.argv[2]},'openharmony'); if(!unlock)process.exit(1);
    process.send('locked'); setInterval(()=>{},1000);`);
  const owner = fork(childFile,[data],{stdio:['ignore','ignore','ignore','ipc']});
  const done = once(owner,'exit');
  try {
    const controller = new AbortController();
    const timer = setTimeout(()=>controller.abort(),5000);
    try { const [message] = await once(owner,'message',{signal:controller.signal}); assert.equal(message,'locked'); }
    finally { clearTimeout(timer); }
    assert.equal(acquireDaemonLock({data},'openharmony'),undefined);
  } finally { owner.kill('SIGKILL'); await done; }
  const unlock = acquireDaemonLock({data},'openharmony');
  assert.equal(typeof unlock,'function');unlock();
});
