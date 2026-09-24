import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';

const limit = 128 * 1024;
function readInstruction(file) {
  let fd;
  try {
    fd = fs.openSync(file, fs.constants.O_RDONLY | fs.constants.O_NOFOLLOW | fs.constants.O_NONBLOCK);
    const stat = fs.fstatSync(fd);
    if (!stat.isFile() || stat.size > limit) return [];
    const bytes = Buffer.alloc(limit + 1);
    let size = 0, count;
    while (size < bytes.length && (count = fs.readSync(fd, bytes, size, bytes.length - size, null)) > 0) size += count;
    if (size > limit) return [];
    const content = new TextDecoder('utf-8', { fatal: true, ignoreBOM: true }).decode(bytes.subarray(0, size));
    if (content.includes('\0')) return [];
    return [{ path: file, content }];
  } catch { return []; }
  finally { if (fd !== undefined) fs.closeSync(fd); }
}

// Load each run afresh: machine defaults first, project-specific guidance second.
export function agentInstructions(cwd, home = os.homedir()) {
  const files = [path.resolve(home, '.pi/agent/AGENTS.md'), path.resolve(cwd, 'AGENTS.md')];
  return [...new Set(files)].flatMap(readInstruction);
}
