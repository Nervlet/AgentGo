export interface RemoteEntry { name: string; path: string; kind: string; }
export interface RemoteDirectory { path: string; entries: RemoteEntry[]; more: boolean; }
export interface RemoteFile { path: string; text: string; size: number; binary: boolean; truncated: boolean; }
export type ChangeScope = 'working' | 'staged' | 'untracked' | 'commit';
export interface GitChange { id: string; path: string; previousPath: string; status: string; scope: ChangeScope; }
export interface GitStatus { root: string; branch: string; changes: GitChange[]; }
export interface GitCommit { hash: string; parents: string[]; author: string; timestamp: number; refs: string; subject: string; }
export interface GitHistory { root: string; commits: GitCommit[]; refs: string[]; more: boolean; }
export interface GitEdge { from: number; to: number; upper: boolean; }
export interface GitGraphRow { commit: GitCommit; lane: number; lanes: number; edges: GitEdge[]; }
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
  const records = raw.split('\0'), changes: GitChange[] = [];
  for (let i = 0; i < records.length; i++) {
    const record = records[i]; if (record.length < 4) continue;
    const x = record[0], y = record[1], path = record.slice(3);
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
  const records = raw.split('\0'), changes: GitChange[] = [];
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
  const records = raw.split('\0'), commits: GitCommit[] = [];
  for (let i = 0; i + 5 < records.length; i += 6) {
    const hash = records[i].trim(); if (!/^[a-f0-9]{40,64}$/.test(hash)) continue;
    commits.push({ hash, parents: records[i + 1].split(' ').filter((p: string) => p.length > 0),
      author: records[i + 2], timestamp: Number(records[i + 3]), refs: records[i + 4], subject: records[i + 5] });
  }
  return commits;
}
// Track parent hashes across rows, including merges and lanes that continue beyond this page.
export function buildGitGraph(commits: GitCommit[]): GitGraphRow[] {
  const rows: GitGraphRow[] = []; let lanes: string[] = [];
  commits.forEach((commit: GitCommit) => {
    let lane = lanes.indexOf(commit.hash);
    if (lane < 0) { lane = lanes.length; lanes.push(commit.hash); }
    const before = lanes.slice(); const after = lanes.slice(); after.splice(lane, 1);
    commit.parents.forEach((parent: string, index: number) => {
      if (!after.includes(parent)) after.splice(Math.min(lane + index, after.length), 0, parent);
    });
    const edges: GitEdge[] = [];
    before.forEach((hash: string, from: number) => {
      edges.push({ from, to: from, upper: true });
      if (hash !== commit.hash) edges.push({ from, to: after.indexOf(hash), upper: false });
    });
    commit.parents.forEach((parent: string) => edges.push({ from: lane, to: after.indexOf(parent), upper: false }));
    rows.push({ commit, lane, lanes: Math.max(before.length, after.length), edges }); lanes = after;
  });
  return rows;
}
export function parseDiff(text: string): DiffLine[] {
  let oldLine = 0, newLine = 0, inHunk = false;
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

export interface RemoteDirectorySource { directories(path: string, limit: number): Promise<RemoteDirectory>; }
