import fs from 'node:fs';
import path from 'node:path';
import { loadPi } from './pi-adapter.mjs';
import { privateDirectory } from './paths.mjs';
import { fail, identifier } from './errors.mjs';
import { TURN_CHANGES_TYPE } from './turn-changes.mjs';

function userText(message) {
  const content = message.content;
  return typeof content === 'string' ? content :
    (Array.isArray(content) ? content.filter(block => block.type === 'text').map(block => block.text).join('\n') : '');
}

function ownedDirectory(directory) {
  let stat;
  try { stat = fs.lstatSync(directory); }
  catch { fail('FORK_SOURCE_UNAVAILABLE', '原会话的 Pi 历史尚不可用'); }
  if (!stat.isDirectory() || stat.isSymbolicLink() || (process.getuid && stat.uid !== process.getuid()))
    fail('UNSAFE_DATA_DIRECTORY', '远端数据目录权限不正确');
  return fs.realpathSync(directory);
}

function readSource(piDir, cwd, sdk) {
  // Match continueRecent's cwd filtering and filesystem-mtime order. Opening a
  // persisted SessionManager can migrate its source file, so load read-only.
  const candidates = fs.readdirSync(piDir).filter(name => name.endsWith('.jsonl')).map(name => {
    const file = path.join(piDir, name);
    const stat = fs.lstatSync(file);
    if (!stat.isFile() || stat.isSymbolicLink() || (process.getuid && stat.uid !== process.getuid()))
      fail('UNSAFE_DATA_DIRECTORY', 'Pi 会话文件权限不正确');
    return { file, mtime: stat.mtimeMs };
  }).sort((a, b) => b.mtime - a.mtime);
  for (const candidate of candidates) {
    const fd = fs.openSync(candidate.file, fs.constants.O_RDONLY | fs.constants.O_NOFOLLOW);
    let complete;
    try {
      const stat = fs.fstatSync(fd);
      if (!stat.isFile() || (process.getuid && stat.uid !== process.getuid()))
        fail('UNSAFE_DATA_DIRECTORY', 'Pi 会话文件权限不正确');
      // Pin the read to this size. Pi may append while we read, but only a
      // newline-terminated record belongs to the captured history.
      const bytes = Buffer.allocUnsafe(stat.size);
      let offset = 0;
      while (offset < bytes.length) {
        const count = fs.readSync(fd, bytes, offset, bytes.length - offset, offset);
        if (!count) fail('FORK_HISTORY_INVALID', '原会话历史不完整，无法安全创建分支');
        offset += count;
      }
      complete = bytes.toString('utf8', 0, Math.max(0, bytes.lastIndexOf(10) + 1));
    } finally { fs.closeSync(fd); }
    const lines = complete.split('\n').filter(line => line.trim());
    let header;
    try { header = JSON.parse(lines[0]); } catch { continue; }
    if (header?.type !== 'session' || typeof header.cwd !== 'string' || path.resolve(header.cwd) !== cwd) continue;
    let entries;
    try { entries = lines.map(line => JSON.parse(line)); }
    catch { fail('FORK_HISTORY_INVALID', '原会话历史不完整，无法安全创建分支'); }
    if (header.version !== sdk.CURRENT_SESSION_VERSION)
      fail('FORK_HISTORY_INVALID', '原会话历史版本不兼容，无法创建分支');
    const seen = new Set();
    for (const entry of entries.slice(1)) {
      if (!entry || typeof entry.id !== 'string' || seen.has(entry.id) || entry.type === 'session' ||
          (entry.parentId !== null && !seen.has(entry.parentId)))
        fail('FORK_HISTORY_INVALID', '原会话历史不完整，无法安全创建分支');
      seen.add(entry.id);
    }
    return { file: candidate.file, manager: sdk.SessionManager.inMemory(cwd, undefined, entries) };
  }
  fail('FORK_SOURCE_UNAVAILABLE', '原会话的 Pi 历史尚不可用');
}

/**
 * Fork the real Pi branch immediately before a durable historical user entry.
 * The source can still be appending. This never replays a visible transcript
 * or writes the source. The target Pi directory must not exist.
 */
export async function forkPiSession({ sourceDir, targetDir, cwd, historyCwd = cwd, entryId }, { load = loadPi } = {}) {
  identifier(entryId, 'Pi message id');
  if (typeof cwd !== 'string' || !path.isAbsolute(cwd))
    fail('INVALID_DIRECTORY', '请选择远端绝对目录');
  const resolvedCwd = path.resolve(cwd);
  const source = ownedDirectory(sourceDir);
  const sourcePi = ownedDirectory(path.join(source, 'pi'));
  const { sdk } = await load();
  if (!sdk.SessionManager?.inMemory || !sdk.CURRENT_SESSION_VERSION)
    fail('SDK_INCOMPATIBLE', 'Pi 组件不支持会话分支，请重新准备远端组件');
  const { file, manager } = readSource(sourcePi, path.resolve(historyCwd), sdk);
  const branch = manager.getBranch();
  const selected = manager.getEntry(entryId);
  if (!selected || selected.type !== 'message' || selected.message?.role !== 'user' ||
      !branch.some(entry => entry.id === entryId))
    fail('FORK_MESSAGE_UNAVAILABLE', '这条消息不在当前 Pi 会话历史中，无法创建分支');
  const retained = selected.parentId === null ? [] : manager.getBranch(selected.parentId);
  const header = sdk.SessionManager.inMemory(resolvedCwd, { parentSession: file }).getHeader();
  if (typeof targetDir !== 'string' || !path.isAbsolute(targetDir))
    fail('INVALID_ARGUMENT', '分支必须使用独立的会话目录');
  // Resolve existing ancestors before mkdir so aliases cannot put the fork inside
  // the source, and an invalid target does not mutate the source directory.
  let ancestor = path.resolve(targetDir);
  const suffix = [];
  while (!fs.existsSync(ancestor)) { suffix.unshift(path.basename(ancestor)); ancestor = path.dirname(ancestor); }
  const destination = path.join(fs.realpathSync(ancestor), ...suffix);
  if (destination === source || destination.startsWith(source + path.sep) || source.startsWith(destination + path.sep))
    fail('INVALID_ARGUMENT', '分支必须使用独立的会话目录');
  const target = privateDirectory(targetDir);
  const piDir = path.join(target, 'pi');
  try { fs.mkdirSync(piDir, { mode: 0o700 }); }
  catch (error) {
    if (error.code === 'EEXIST') fail('FORK_TARGET_EXISTS', '目标会话已包含 Pi 历史');
    throw error;
  }
  const sessionFile = path.join(piDir, header.timestamp.replace(/[:.]/g, '-') + '_' + header.id + '.jsonl');
  const pendingFile = sessionFile + '.pending';
  try {
    // Persist a header even for the first user message so continueRecent resumes
    // this exact empty branch. The SDK defers a new session's first disk write.
    const fd = fs.openSync(pendingFile, 'wx', 0o600);
    try {
      for (const entry of [header, ...retained]) fs.writeFileSync(fd, JSON.stringify(entry) + '\n');
      fs.fsyncSync(fd);
    } finally { fs.closeSync(fd); }
    if (retained.some(entry => entry.type === 'custom' && entry.customType === TURN_CHANGES_TYPE && entry.data.state === 'completed'))
      fs.cpSync(path.join(source, 'changes.git'), path.join(target, 'changes.git'), {
        recursive:true,
        // Older diffs use retained trees. The active turn may be replacing the
        // private Git index or publishing loose objects and refs atomically.
        filter: file => path.basename(file) !== 'index' && !path.basename(file).endsWith('.lock') && !path.basename(file).startsWith('tmp_')
      });
    fs.renameSync(pendingFile, sessionFile);
  } catch (error) {
    try { fs.unlinkSync(pendingFile); } catch {}
    try { fs.rmdirSync(piDir); } catch {}
    throw error;
  }
  const draft = userText(selected.message);
  return {
    entryId,
    parentEntryId: selected.parentId,
    sourcePiSessionId: manager.getSessionId(),
    piSessionId: header.id,
    draft
  };
}
