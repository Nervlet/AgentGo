import { test } from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { spawnSync } from 'node:child_process';
import { loadEts } from '../helpers/ets-loader.mjs';
const models = loadEts('entry/src/main/ets/core/instructions/MachineInstructionsModels.ets');
const protocol = loadEts('entry/src/main/ets/core/instructions/MachineInstructionsProtocol.ets', { './MachineInstructionsModels': models });
const host = { id: 'host-a', name: 'Host', hostname: 'example.test', port: 22, username: 'me', authentication: 'privateKey', credentialId: 'key' };
function fixture(t) {
  const home = fs.mkdtempSync(path.join(os.tmpdir(), 'agentgo-instructions-'));
  const directory = path.join(home, '.pi', 'agent'); fs.mkdirSync(directory, {recursive:true});
  const file = path.join(directory, 'AGENTS.md');
  t.after(() => fs.rmSync(home, { recursive: true, force: true }));
  function run(request, prefix = '', shell = false) {
    const executable = shell ? '/bin/sh' : '/usr/bin/python3';
    const args = shell ? ['-c', protocol.instructionsCommand()] : ['-c', prefix + protocol.INSTRUCTIONS_REMOTE_SCRIPT];
    const result = spawnSync(executable, args, { input: JSON.stringify(request), encoding: 'utf8',
      env: { ...process.env, HOME: home }, timeout: 10000, maxBuffer: 2 * 1024 * 1024 });
    assert.equal(result.error, undefined); assert.equal(result.status, 0, result.stderr);
    return protocol.parseInstructionsReply(result.stdout);
  }
  return { home, directory, file, run };
}
test('machine targets need no project, retain SSH identity and reject removed or mismatched hosts', () => {
  const target = models.resolveInstructionsTarget([host], host.id);
  assert.equal(target.targetId, host.id); assert.equal(target.directory, undefined);
  target.host.hostname = 'mutated'; assert.equal(host.hostname, 'example.test');
  assert.equal(models.resolveInstructionsTarget([], 'local').host, undefined);
  for (const hosts of [[], [{ ...host, removed:true }]]) assert.throws(() => models.resolveInstructionsTarget(hosts, host.id));
  for (const invalid of [{...target,targetId:'other'}, {...target,targetId:'local'}, {...target,host:undefined}]) assert.throws(() => models.validateInstructionsTarget(invalid));
  assert.notEqual(models.instructionsTargetKey(target),models.instructionsTargetKey({...target,host:{...target.host,username:'other'}}));
  assert.equal(models.instructionsContentBytes('🌏'.repeat(128 * 1024 / 4)), 128 * 1024);
  for (const text of ['🌏'.repeat(128 * 1024 / 4 + 1), '中'.repeat(45000), '\uD800', 'text\0secret']) assert.throws(() => models.instructionsContentBytes(text));
});
test('fixed machine path is read without creation, created on save and never touches project instructions', t => {
  const f = fixture(t); fs.rmSync(path.join(f.home,'.pi'),{recursive:true});
  const project = path.join(f.home,'project'); fs.mkdirSync(project); fs.writeFileSync(path.join(project,'AGENTS.md'),'project rules');
  const before = f.run({action:'read'}); assert.equal(before.path,f.file); assert.equal(before.revision,'missing');
  assert.equal(fs.existsSync(f.directory),false);
  f.run({action:'write',content:'machine rules',expectedRevision:'missing'});
  assert.equal(fs.readFileSync(f.file,'utf8'),'machine rules');
  assert.equal(fs.readFileSync(path.join(project,'AGENTS.md'),'utf8'),'project rules');
  assert.throws(()=>f.run({action:'write',directory:project,content:'overwrite',expectedRevision:'missing'}),e=>e.code==='INVALID_TARGET');
  fs.rmSync(path.join(f.home,'.pi'),{recursive:true}); fs.symlinkSync(project,path.join(f.home,'.pi'));
  assert.throws(()=>f.run({action:'read'}),e=>e.code==='INVALID_TARGET');
});
test('missing file differs from unreadable, non-UTF8, oversized and non-file content', t => {
  const f = fixture(t); const missing = f.run({ action: 'read' });
  assert.equal(missing.exists, false); assert.equal(missing.revision, 'missing'); assert.equal(missing.content, '');
  fs.writeFileSync(f.file, Buffer.from([0xff])); assert.throws(() => f.run({ action: 'read' }), error => error.code === 'INVALID_CONTENT');
  fs.writeFileSync(f.file, Buffer.alloc(128 * 1024 + 1)); assert.throws(() => f.run({ action: 'read' }), error => error.code === 'TOO_LARGE');
  fs.unlinkSync(f.file); fs.mkdirSync(f.file); assert.throws(() => f.run({ action: 'read' }), error => error.code === 'NOT_A_FILE');
  fs.rmdirSync(f.file); fs.writeFileSync(f.file, 'private'); fs.chmodSync(f.file, 0);
  if (process.getuid?.() !== 0) assert.throws(() => f.run({ action: 'read' }), error => error.code === 'PERMISSION_DENIED');
  fs.chmodSync(f.file, 0o600);
  assert.throws(() => f.run({ action: 'read', directory: path.join(f.home, 'missing') }), error => error.code === 'INVALID_TARGET');
});
test('create and atomic replace preserve bytes, quotes and permissions through actual shell command', t => {
  const f = fixture(t); const text = '# 工作约定\nUse \u0060npm test\u0060; keep $HOME and $(echo nope) literal.\n🌏\n';
  const created = f.run({ action: 'write', content: text, expectedRevision: 'missing' }, '', true);
  assert.equal(created.content, text); assert.equal(created.exists, true); assert.equal(fs.readFileSync(f.file, 'utf8'), text);
  assert.equal(f.run({ action: 'read' }, '', true).revision, created.revision); fs.chmodSync(f.file, 0o640);
  const saved = f.run({ action: 'write', content: text + 'new rule\n', expectedRevision: created.revision });
  assert.notEqual(saved.revision, created.revision); assert.equal(fs.statSync(f.file).mode & 0o777, 0o640);
  assert.deepEqual(fs.readdirSync(f.directory), ['AGENTS.md']);
});
test('external changes and create/delete conflicts never overwrite a different revision', t => {
  const f = fixture(t); const old = f.run({ action: 'write', content: 'old', expectedRevision: 'missing' });
  fs.writeFileSync(f.file, 'external update');
  assert.throws(() => f.run({ action: 'write', content: 'my draft', expectedRevision: old.revision }), error => error.code === 'CONFLICT');
  assert.equal(fs.readFileSync(f.file, 'utf8'), 'external update');
  assert.throws(() => f.run({ action: 'write', content: 'create draft', expectedRevision: 'missing' }), error => error.code === 'CONFLICT');
  fs.unlinkSync(f.file); assert.throws(() => f.run({ action: 'write', content: 'stale draft', expectedRevision: old.revision }), error => error.code === 'CONFLICT');
  assert.equal(fs.existsSync(f.file), false);
});
test('symlink AGENTS.md cannot redirect reads or writes outside machine instructions', t => {
  const f = fixture(t), outside = path.join(f.home, 'outside.md'); fs.writeFileSync(outside, 'outside'); fs.symlinkSync(outside, f.file);
  assert.throws(() => f.run({ action: 'read' }), error => error.code === 'SYMLINK');
  assert.throws(() => f.run({ action: 'write', content: 'replace', expectedRevision: 'missing' }), error => error.code === 'SYMLINK');
  assert.equal(fs.readFileSync(outside, 'utf8'), 'outside'); assert.equal(fs.lstatSync(f.file).isSymbolicLink(), true);
});
test('late external mutation and atomic replace failure preserve data and clean temporary files', t => {
  const f = fixture(t); const old = f.run({ action: 'write', content: 'old', expectedRevision: 'missing' });
  const mutate = 'import os\n_original_fsync = os.fsync\ndef intercept(fd):\n    with open(' + JSON.stringify(f.file) + ', "w") as out: out.write("late external")\n    _original_fsync(fd)\nos.fsync = intercept\n';
  assert.throws(() => f.run({ action: 'write', content: 'draft', expectedRevision: old.revision }, mutate), error => error.code === 'CONFLICT');
  assert.equal(fs.readFileSync(f.file, 'utf8'), 'late external'); assert.deepEqual(fs.readdirSync(f.directory), ['AGENTS.md']);
  const current = f.run({ action: 'read' });
  const failReplace = 'import os\ndef broken(*args, **kwargs):\n    raise OSError("injected")\nos.replace = broken\n';
  assert.throws(() => f.run({ action: 'write', content: 'new draft', expectedRevision: current.revision }, failReplace), error => error.code === 'IO_FAILED');
  assert.equal(fs.readFileSync(f.file, 'utf8'), 'late external'); assert.deepEqual(fs.readdirSync(f.directory), ['AGENTS.md']);
});
test('reply parser never treats malformed or inconsistent responses as an empty file', () => {
  const prefix = protocol.INSTRUCTIONS_RESPONSE_PREFIX;
  for (const output of ['', 'banner only', prefix + '{', prefix + '{}', prefix + JSON.stringify({ document: { path: '/a/AGENTS.md', content: '', exists: true, revision: 'missing' } })]) assert.throws(() => protocol.parseInstructionsReply(output));
  assert.equal(protocol.parseInstructionsReply('login banner\n' + prefix + JSON.stringify({ document: { path: '/a/AGENTS.md', content: '', exists: false, revision: 'missing' } }) + '\n').exists, false);
});

test('Dev machine writes and locks remain separate from stable and project instructions',t=>{
 const f=fixture(t);fs.writeFileSync(f.file,'stable rules');
 const command=protocol.instructionsCommand('dev');
 const run=request=>{
  const result=spawnSync('/bin/sh',['-c',command],{input:JSON.stringify(request),encoding:'utf8',env:{...process.env,HOME:f.home}});
  assert.equal(result.status,0,result.stderr);return protocol.parseInstructionsReply(result.stdout);
 };
 const before=run({action:'read'});assert.equal(before.exists,false);
 assert.equal(before.path,path.join(f.home,'.agentgo-dev/.pi/agent/AGENTS.md'));
 run({action:'write',content:'dev rules',expectedRevision:'missing'});
 assert.equal(run({action:'read'}).content,'dev rules');assert.equal(fs.readFileSync(f.file,'utf8'),'stable rules');
 assert.ok(fs.existsSync(path.join(f.home,'.agentgo-dev/instructions-locks')));
 assert.equal(fs.existsSync(path.join(f.home,'.agentgo/instructions-locks')),false);
 assert.throws(()=>protocol.instructionsCommand('unknown'));
});
