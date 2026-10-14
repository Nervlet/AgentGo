import fs from 'node:fs';
import path from 'node:path';
import {execFile} from 'node:child_process';
import {promisify} from 'node:util';
import {privateDirectory} from './paths.mjs';
import {identifier, fail} from './errors.mjs';

const execute = promisify(execFile);
const gitOptions = ['-c', 'core.quotepath=false', '-c', 'core.fsmonitor=false', '-c', 'gc.auto=0'];
const diffOptions = ['--no-ext-diff', '--no-textconv', '--no-color', '--find-renames'];
export const TURN_CHANGES_TYPE = 'agentgo.turn-changes';

/** Private Git objects retain worktree contents without touching the project's index or refs. */
export class TurnChangeStore {
  constructor(sessionDir, cwd) {
    this.sessionDir = path.resolve(sessionDir);
    this.directory = path.join(sessionDir, 'changes.git');
    this.cwd = cwd;
  }
  async git(args, {privateRepo = true, input, maxBuffer = 32 * 1024 * 1024} = {}) {
    const command = [...gitOptions, ...(privateRepo ? ['--git-dir=' + this.directory] : []), ...args];
    const running = execute('git', command, {cwd:privateRepo ? path.dirname(this.directory) : this.cwd, encoding:'utf8', maxBuffer, timeout:60000,
      env:{...process.env, GIT_TERMINAL_PROMPT:'0', GIT_LITERAL_PATHSPECS:'1'}});
    running.child.stdin.end(input);
    return (await running).stdout;
  }
  async capture(root) {
    if (!fs.existsSync(this.directory)) {
      privateDirectory(this.directory);
      await this.git(['init', '--bare', '--quiet', this.directory], {privateRepo:false});
    }
    if (!root) {
      try { root = (await this.git(['rev-parse', '--show-toplevel'], {privateRepo:false})).trim(); }
      catch { root = this.cwd; }
    }
    let names;
    try { names = await this.git(['-C', root, 'ls-files', '--cached', '--others', '--exclude-standard', '-z'], {privateRepo:false}); }
    catch { names = await this.git(['-C', root, '--work-tree=' + root, 'ls-files', '--cached', '--others', '--exclude-standard', '-z']); }
    const files = [...new Set(names.split('\0').filter(Boolean))].filter(name => {
      const absolute = path.join(root, name);
      if (this.sessionDir !== root && (absolute === this.sessionDir || absolute.startsWith(this.sessionDir + path.sep))) return false;
      if (absolute === this.directory || absolute.startsWith(this.directory + path.sep)) return false;
      try { fs.lstatSync(path.join(root, name)); return true; }
      catch (error) { if (error.code === 'ENOENT') return false; throw error; }
    });
    await this.git(['read-tree', '--empty']);
    if (files.length) await this.git(['-C', root, '--work-tree=' + root, 'add', '--force', '--pathspec-from-file=-', '--pathspec-file-nul'], {input:files.join('\0') + '\0'});
    return {root, tree:(await this.git(['write-tree'])).trim()};
  }
  async retain(turnId, phase, tree) {
    identifier(turnId, 'Pi turn id');
    await this.git(['update-ref', 'refs/turns/' + turnId + '/' + phase, tree]);
  }
  async files(before, after) {
    const [names, counts] = await Promise.all([
      this.git(['diff', ...diffOptions, '--name-status', '-z', before, after]),
      this.git(['diff', ...diffOptions, '--numstat', '-z', before, after])
    ]);
    const records = names.split('\0'), files = [];
    for (let index = 0; index < records.length && records[index];) {
      const status = records[index++][0], first = records[index++];
      const renamed = status === 'R' || status === 'C';
      files.push({path:renamed ? records[index++] : first, previousPath:renamed ? first : '', status, added:0, removed:0, binary:false});
    }
    const byPath = new Map(files.map(file => [file.path, file]));
    const stats = counts.split('\0');
    for (let index = 0; index < stats.length && stats[index];) {
      const record = stats[index++], match = /^(\d+|-)\t(\d+|-)\t([\s\S]*)$/.exec(record);
      if (!match) continue;
      let name = match[3];
      if (!name) { index++; name = stats[index++]; }
      const file = byPath.get(name);
      if (file) { file.binary = match[1] === '-'; file.added = Number(match[1]) || 0; file.removed = Number(match[2]) || 0; }
    }
    return files;
  }
  async read(record, filePath, {offset = 0, limit = 400} = {}) {
    const {before, after, files, ...metadata} = record;
    const changes = {...metadata, fileCount:files.length, files:[], nextOffset:0, hasMore:false};
    if (changes.state !== 'completed') return changes;
    if (filePath === undefined) {
      if (!Number.isSafeInteger(offset) || offset < 0 || offset > files.length || !Number.isInteger(limit) || limit < 1 || limit > 1000)
        fail('INVALID_CURSOR', '文件列表分页位置无效');
      const page = []; let bytes = 0;
      for (let index = offset; index < files.length && page.length < limit; index++) {
        const size = Buffer.byteLength(JSON.stringify(files[index]));
        if (page.length && bytes + size > 256 * 1024) break;
        page.push(files[index]); bytes += size;
      }
      const nextOffset = offset + page.length;
      return {...changes, files:page, nextOffset, hasMore:nextOffset < files.length};
    }
    const file = files.find(file => file.path === filePath);
    if (!file) fail('CHANGE_NOT_FOUND', '此文件在所选轮次没有改动');
    let text, clipped = false;
    try {
      text = await this.git(['diff', ...diffOptions, before, after, '--', ...new Set([file.previousPath, file.path].filter(Boolean))], {maxBuffer:1024 * 1024});
    } catch (error) {
      if (error.code !== 'ERR_CHILD_PROCESS_STDIO_MAXBUFFER' || !error.stdout) throw error;
      text = error.stdout; clipped = true;
    }
    const lines = text.split('\n'), patch = lines.slice(0, 4000).join('\n').slice(0, 256000);
    return {...changes, path:filePath, patch, truncated:clipped || patch.length < text.length};
  }
}

/** Pi owns message identity and history; this extension records only file-state references and summaries. */
export function turnChangesExtension(config, getManager, onChanged) {
  const store = new TurnChangeStore(config.sessionDir, config.cwd);
  let active;
  function identify() {
    if (!active || active.turnId) return;
    const user = getManager().getBranch().findLast(entry => entry.type === 'message' && entry.message?.role === 'user');
    if (user) active.turnId = user.id;
  }
  function persist(record) { getManager().appendCustomEntry(TURN_CHANGES_TYPE, structuredClone(record)); }
  async function finish() {
    if (!active) return;
    identify();
    const record = active; active = undefined;
    if (!record.turnId) return;
    try {
      if (!record.before) throw Error('baseline unavailable');
      const after = await store.capture(record.root);
      record.after = after.tree;
      record.files = await store.files(record.before, record.after);
      await store.retain(record.turnId, 'before', record.before);
      await store.retain(record.turnId, 'after', record.after);
      record.state = 'completed';
    } catch { record.state = 'unavailable'; record.error = '本轮文件快照未完整保存，无法查看完整差异'; }
    persist(record); onChanged?.();
  }
  function resume() {
    const branch = getManager().getBranch();
    const user = branch.findLast(entry => entry.type === 'message' && entry.message?.role === 'user');
    if (!user) return;
    const previous = branch.findLast(entry => entry.type === 'custom' && entry.customType === TURN_CHANGES_TYPE && entry.data?.turnId === user.id)?.data;
    // Continue the original file diff instead of replacing it with only the retry's changes.
    active = { turnId:user.id, root:previous?.root ?? config.cwd, before:previous?.before, state:'running', files:[] };
    persist(active);
  }
  return {finish, resume, extension:{name:'agentgo-turn-changes', factory(pi) {
    pi.on('message_start', async event => {
      if (event.message.role === 'user') {
        await finish();
        active = {turnId:'', root:config.cwd, state:'running', files:[]};
        try { const before = await store.capture(); active.root = before.root; active.before = before.tree; }
        catch { active.state = 'unavailable'; active.error = '无法保存本轮开始前的文件状态'; }
      } else if (event.message.role === 'assistant' && active && !active.turnId) {
        identify(); if (active.turnId) persist(active);
      }
    });
    pi.on('agent_settled', finish);
  }}};
}
