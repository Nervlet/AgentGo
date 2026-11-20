import fs from 'node:fs';
import path from 'node:path';
import { createHash } from 'node:crypto';
import { RUNTIME_DIRECTORY } from './runtime-distribution.mjs';

export const digest = value => createHash('sha256').update(value).digest('hex');

// Keep the fast path deliberately narrow: existing UI implementation bodies only.
// Imports, component declarations, decorators and fields need a new baseline.
function structure(source) {
  const imports = source.match(/^\s*import\b[\s\S]*?;/gm) || [];
  const firstMethod = source.search(/^  (?:@Builder\s+)?(?:(?:private|public|protected|async|static)\s+)*\w+\([^\n]*\)[^{\n]*\{/m);
  const declarations = source.split('\n')
    .filter(line => /^\s*(?:import\b|export\b|@|(?:private |public )?(?:readonly )?\w+\??\s*:)/.test(line)).join('\n');
  return JSON.stringify([imports, firstMethod >= 0 ? source.slice(0, firstMethod) : source, declarations]);
}

export function planDeployment(before, after, readBefore, readAfter) {
  if (!before) return { mode: 'full', reason: '尚未建立热重载基线', files: [] };
  const files = [...new Set([...Object.keys(before), ...Object.keys(after)])]
    .filter(file => before[file] !== after[file]).sort();
  if (!files.length) return { mode: 'unchanged', files };
  for (const file of files) {
    if (!before[file] || !after[file]) return { mode: 'full', reason: `新增或删除文件：${file}`, files };
    if (!/^entry\/src\/main\/ets\/.+\/components\/.+\.ets$/.test(file)) {
      return { mode: 'full', reason: `变更超出 UI 热重载范围：${file}`, files };
    }
    let oldSource;
    let newSource;
    try {
      oldSource = readBefore(file);
      newSource = readAfter(file);
      if (digest(oldSource) !== before[file]) throw new Error('Snapshot changed');
    } catch { return { mode: 'full', reason: `构建副本已失效：${file}`, files }; }
    if (/@Entry\b|@Concurrent\b|\b(?:taskpool|worker)\b/.test(newSource) || structure(oldSource) !== structure(newSource)) {
      return { mode: 'full', reason: `组件结构、导入或执行环境发生变化：${file}`, files };
    }
  }
  return { mode: 'hot', files };
}

export function deploymentInputs(root, files) {
  const inputs = {};
  const relevant = file => /^(?:entry\/|AppScope\/|hvigor\/|packages\/|plugins\/|scripts\/|hvigorfile\.ts$|oh-package)/.test(file) &&
    !/(?:^|\/)(?:test|tests|node_modules|oh_modules|build)(?:\/|$)/.test(file) && !/\.(?:md|log)$/.test(file);
  for (const file of files.filter(relevant)) {
    const absolute = path.join(root, file);
    if (fs.existsSync(absolute) && fs.statSync(absolute).isFile()) inputs[file] = digest(fs.readFileSync(absolute));
  }
  // Generated runtime/native assets are ignored by git but affect the installed HAP.
  function visit(directory) {
    for (const entry of fs.readdirSync(path.join(root, directory), { withFileTypes: true })) {
      const relative = path.posix.join(directory, entry.name);
      if (entry.isDirectory()) visit(relative);
      else if (entry.isFile()) inputs[relative] = digest(fs.readFileSync(path.join(root, relative)));
    }
  }
  visit('entry/src');
  visit('AppScope');
  if (fs.existsSync(path.join(root, RUNTIME_DIRECTORY))) visit(RUNTIME_DIRECTORY);
  return inputs;
}

export function baselineMatches(state, current) {
  return state?.schema === 1 && ['updateTime', 'versionCode', 'uid'].every(key =>
    Number.isSafeInteger(state.installed?.[key]) && state.installed[key] === current?.[key]);
}

export function parseDeployArguments(args) {
  let target;
  let full = false;
  let stop = false;
  for (let index = 0; index < args.length; index++) {
    if (args[index] === '--target') target = args[++index];
    else if (args[index] === '--full') full = true;
    else if (args[index] === '--stop') stop = true;
    else throw new Error('Usage: node scripts/deploy-dev.mjs --target <HDC target> [--full|--stop]');
  }
  if (!target || !/^[A-Za-z0-9_.:-]+$/.test(target) || target.startsWith('-') || (full && stop)) {
    throw new Error('必须指定一个明确的 HDC 设备；--full 和 --stop 不能同时使用。');
  }
  return { target, full, stop };
}
