import { localized } from '../../../shared/i18n/Localization';
export interface RemoteEntry { name: string; path: string; kind: string; }
export interface RemoteDirectory { path: string; entries: RemoteEntry[]; more: boolean; }
export interface RemoteFile { path: string; text: string; size: number; binary: boolean; truncated: boolean; imageSource?: string; }
export type DiffScope = 'current_turn' | 'uncommitted' | 'unstaged' | 'staged';
export type ChangeScope = 'working' | 'staged' | 'untracked' | 'commit' | 'uncommitted' | 'current_turn';
export interface GitChange { id: string; path: string; previousPath: string; status: string; scope: ChangeScope; added?: number; removed?: number; binary?: boolean; }
export function diffScopeLabel(scope: DiffScope): string {
  if (scope === 'current_turn') return localized($r('app.string.workspace_current_turn'));
  if (scope === 'unstaged') return localized($r('app.string.workspace_unstaged'));
  if (scope === 'staged') return localized($r('app.string.workspace_staged'));
  return localized($r('app.string.workspace_all_uncommitted'));
}
export interface GitStatus { root: string; branch: string; changes: GitChange[]; }
export interface GitCommit { hash: string; parents: string[]; author: string; timestamp: number; refs: string; subject: string; }
export interface GitHistory { root: string; commits: GitCommit[]; refs: string[]; more: boolean; snapshot?: string; }
export interface GitEdge { from: number; to: number; upper: boolean; colorIndex: number; }
export interface GitGraphRow { commit: GitCommit; lane: number; lanes: number; colorIndex: number; edges: GitEdge[]; }
export interface DiffLine { text: string; kind: string; oldLine: string; newLine: string; }

export function parentPath(path: string): string {
  const index = path.lastIndexOf('/'); return index < 0 ? '' : path.slice(0, index);
}
export function displayPath(path: string): string { return path.replace(/\n/g, '↵').replace(/\r/g, '↵').replace(/\t/g, '⇥'); }
export interface WorkspaceBreadcrumb { label: string; path: string; file: boolean; }
export function workspaceBreadcrumbs(directory: string, path: string, filePath: string = ''): WorkspaceBreadcrumb[] {
  const rootLabel = directory.replace(/\/+$/, '') || (directory.startsWith('/') ? '/' : '.');
  const crumbs: WorkspaceBreadcrumb[] = [{ label: displayPath(rootLabel), path: '', file: false }];
  const parts = path.split('/').filter((part: string) => part.length > 0);
  let target = '';
  parts.forEach((part: string) => {
    target = target ? target + '/' + part : part;
    crumbs.push({ label: displayPath(part), path: target, file: false });
  });
  if (filePath) crumbs.push({ label: displayPath(filePath.slice(filePath.lastIndexOf('/') + 1)), path: filePath, file: true });
  return crumbs;
}
export function fileLanguage(path: string): string {
  const ext = path.split('.').pop()?.toLowerCase() ?? '';
  if (ext === 'ets' || ext === 'tsx') return 'typescript';
  if (ext === 'jsx' || ext === 'mjs' || ext === 'cjs') return 'javascript';
  if (ext === 'h' || ext === 'hpp' || ext === 'cc' || ext === 'c') return 'cpp';
  if (ext === 'html' || ext === 'svg') return 'xml';
  if (ext === 'zsh' || ext === 'sh' || path.endsWith('Dockerfile')) return 'bash';
  return ext;
}
export function parseStatus(raw: string): GitChange[] {
  const records = raw.split('\0');
  const changes: GitChange[] = [];
  for (let i = 0; i < records.length; i++) {
    const record = records[i]; if (record.length < 4) continue;
    const x = record[0];
    const y = record[1];
    const path = record.slice(3);
    const previousPath = x === 'R' || x === 'C' || y === 'R' || y === 'C' ? records[++i] || '' : '';
    if (x === '?' && y === '?') changes.push({ id: 'untracked:' + path, path, previousPath, status: '?', scope: 'untracked' });
    else if (x === 'U' || y === 'U' || record.slice(0, 2) === 'AA' || record.slice(0, 2) === 'DD') {
      changes.push({ id: 'working:' + path, path, previousPath, status: 'U', scope: 'working' });
    } else {
      if (x !== ' ' && x !== '!') changes.push({ id: 'staged:' + path, path, previousPath, status: x, scope: 'staged' });
      if (y !== ' ' && y !== '!') changes.push({ id: 'working:' + path, path, previousPath, status: y, scope: 'working' });
    }
  }
  return changes;
}
export function parseCommitFiles(raw: string): GitChange[] {
  const records = raw.split('\0');
  const changes: GitChange[] = [];
  for (let i = 0; i < records.length;) {
    const status = records[i++].replace(/^\n+/, ''); if (!status) continue;
    const first = records[i++] || '';
    const renamed = status[0] === 'R' || status[0] === 'C';
    const path = renamed ? records[i++] || '' : first;
    if (path) changes.push({ id: 'commit:' + path, path, previousPath: renamed ? first : '', status: status[0], scope: 'commit' });
  }
  return changes;
}
export function parseLog(raw: string): GitCommit[] {
  const records = raw.split('\0');
  const commits: GitCommit[] = [];
  for (let i = 0; i + 5 < records.length; i += 6) {
    const hash = records[i].trim(); if (!/^[a-f0-9]{40,64}$/.test(hash)) continue;
    commits.push({ hash, parents: records[i + 1].split(' ').filter((p: string) => p.length > 0),
      author: records[i + 2], timestamp: Number(records[i + 3]), refs: records[i + 4], subject: records[i + 5] });
  }
  return commits;
}
interface GitGraphTrack { hash: string; colorIndex: number; }

// Rows arrive in topological order. Keep live tracks in stable columns and reuse only
// vacant slots. A parent outside this page remains a live track, so adding another
// page never changes the geometry or colors of rows that are already visible.
export function buildGitGraph(commits: GitCommit[]): GitGraphRow[] {
  const rows: GitGraphRow[] = [];
  const tracks: GitGraphTrack[] = [];
  let nextColor = 0;
  commits.forEach((commit: GitCommit) => {
    const before = tracks.slice();
    let lane = tracks.findIndex((track: GitGraphTrack) => track.hash === commit.hash);
    if (lane < 0) {
      lane = tracks.findIndex((track: GitGraphTrack) => track.hash.length === 0);
      if (lane < 0) lane = tracks.length;
      tracks[lane] = { hash: commit.hash, colorIndex: nextColor++ };
    }
    const colorIndex = tracks[lane].colorIndex;
    tracks[lane] = { hash: '', colorIndex: -1 };
    const edges: GitEdge[] = [];
    before.forEach((track: GitGraphTrack, column: number) => {
      if (!track.hash) return;
      edges.push({ from: column, to: column, upper: true, colorIndex: track.colorIndex });
      if (column !== lane) {
        edges.push({ from: column, to: column, upper: false, colorIndex: track.colorIndex });
      }
    });
    const parents: string[] = [];
    commit.parents.forEach((parent: string) => {
      if (parent && parent !== commit.hash && !parents.includes(parent)) parents.push(parent);
    });
    parents.forEach((parent: string, index: number) => {
      let target = tracks.findIndex((track: GitGraphTrack) => track.hash === parent);
      if (target < 0) {
        // The first parent continues this commit's track. Other parents branch
        // into free columns; an existing parent track is shared on convergence.
        target = index === 0 ? lane : tracks.findIndex((track: GitGraphTrack) => !track.hash);
        if (target < 0) target = tracks.length;
        tracks[target] = { hash: parent, colorIndex: index === 0 ? colorIndex : nextColor++ };
      }
      edges.push({ from: lane, to: target, upper: false, colorIndex: tracks[target].colorIndex });
    });
    rows.push({ commit, lane, lanes: Math.max(lane + 1, before.length, tracks.length), colorIndex, edges });
    while (tracks.length > 0 && !tracks[tracks.length - 1].hash) tracks.pop();
  });
  return rows;
}
export function parseDiff(text: string): DiffLine[] {
  let oldLine = 0;
  let newLine = 0;
  let inHunk = false;
  return text.split('\n').map((line: string): DiffLine => {
    const hunk = /^@@ -([0-9]+)(?:,[0-9]+)? \+([0-9]+)(?:,[0-9]+)? @@/.exec(line);
    if (hunk) { oldLine = Number(hunk[1]); newLine = Number(hunk[2]); inHunk = true; return { text: line, kind: 'hunk', oldLine: '', newLine: '' }; }
    if (line.startsWith('diff ') || line.startsWith('--- ') || line.startsWith('+++ ') || line.startsWith('@@@')) {
      inHunk = false; return { text: line, kind: 'header', oldLine: '', newLine: '' };
    }
    if (inHunk && line.startsWith('+')) return { text: line, kind: 'add', oldLine: '', newLine: String(newLine++) };
    if (inHunk && line.startsWith('-')) return { text: line, kind: 'delete', oldLine: String(oldLine++), newLine: '' };
    if (inHunk && line.startsWith(' ')) return { text: line, kind: 'context', oldLine: String(oldLine++), newLine: String(newLine++) };
    return { text: line, kind: 'header', oldLine: '', newLine: '' };
  });
}

export interface RemoteDirectorySource {
  directories(path: string, limit: number): Promise<RemoteDirectory>;
  createDirectory(parent: string, name: string): Promise<string>;
}

export const DIRECTORY_NAME_LIMIT: number = 255;
export function validDirectoryName(name: string): boolean {
  return !!name.trim() && name.length <= DIRECTORY_NAME_LIMIT && name !== '.' && name !== '..' && !/[\/\x00-\x1f\x7f]/.test(name);
}

const DIFF_CELL_LIMIT = 400000;
function diffLine(kind: string, text: string, oldLine: number, newLine: number): DiffLine {
  return { text, kind, oldLine: oldLine > 0 ? String(oldLine) : '', newLine: newLine > 0 ? String(newLine) : '' };
}
/** Line diff between the remote text and the local draft, bounded for phone-sized files. */
export function lineDiff(remote: string, draft: string): DiffLine[] {
  const before = remote.split('\n');
  const after = draft.split('\n');
  let prefix = 0;
  while (prefix < before.length && prefix < after.length && before[prefix] === after[prefix]) prefix++;
  let suffix = 0;
  while (suffix < before.length - prefix && suffix < after.length - prefix &&
    before[before.length - 1 - suffix] === after[after.length - 1 - suffix]) suffix++;
  const removed = before.slice(prefix, before.length - suffix);
  const added = after.slice(prefix, after.length - suffix);
  const middle: DiffLine[] = [];
  if (removed.length * added.length <= DIFF_CELL_LIMIT) {
    const columns = added.length + 1;
    const table = new Int32Array((removed.length + 1) * columns);
    for (let i = removed.length - 1; i >= 0; i--) {
      for (let j = added.length - 1; j >= 0; j--) {
        table[i * columns + j] = removed[i] === added[j] ? table[(i + 1) * columns + j + 1] + 1 :
          Math.max(table[(i + 1) * columns + j], table[i * columns + j + 1]);
      }
    }
    let i = 0;
    let j = 0;
    while (i < removed.length && j < added.length) {
      if (removed[i] === added[j]) { middle.push(diffLine('context', removed[i], prefix + i + 1, prefix + j + 1)); i++; j++; }
      else if (table[(i + 1) * columns + j] >= table[i * columns + j + 1]) { middle.push(diffLine('delete', removed[i], prefix + i + 1, 0)); i++; }
      else { middle.push(diffLine('add', added[j], 0, prefix + j + 1)); j++; }
    }
    while (i < removed.length) { middle.push(diffLine('delete', removed[i], prefix + i + 1, 0)); i++; }
    while (j < added.length) { middle.push(diffLine('add', added[j], 0, prefix + j + 1)); j++; }
  } else {
    for (let i = 0; i < removed.length; i++) middle.push(diffLine('delete', removed[i], prefix + i + 1, 0));
    for (let j = 0; j < added.length; j++) middle.push(diffLine('add', added[j], 0, prefix + j + 1));
  }
  const rows: DiffLine[] = [];
  for (let i = 0; i < prefix; i++) rows.push(diffLine('context', before[i], i + 1, i + 1));
  middle.forEach((line: DiffLine) => rows.push(line));
  for (let i = suffix; i > 0; i--) {
    const index = before.length - i;
    rows.push(diffLine('context', before[index], index + 1, after.length - i + 1));
  }
  return rows;
}
