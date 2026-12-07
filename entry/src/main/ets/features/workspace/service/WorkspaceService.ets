import { localized } from '../../../shared/i18n/Localization';
import { DOCUMENT_IMAGE_LIMIT, IMAGE_PREVIEW_BYTES, IMAGE_PREVIEW_CHUNK, imagePreviewMime } from '../../../core/files/FilePreview';
import { util } from '@kit.ArkTS';
import { SshCommandRunner } from '../../../core/ssh/SshCommandSession';
import { WorkspaceFileSource } from './WorkspaceBackend';
import { GitBranchChoice, GitBranchChoices, WorkspaceContext } from '../../../core/workspace/WorkspaceBranches';
import { RemoteDirectorySource, RemoteDirectory, RemoteEntry, RemoteFile, GitStatus, GitHistory, GitChange, GitCommit, DiffScope,
  parseStatus, parseCommitFiles, parseLog, validDirectoryName } from '../model/WorkspaceModels';

export { GitBranchChoice, GitBranchChoices } from '../../../core/workspace/WorkspaceBranches';
export const FILE_PREVIEW_BYTES: number = 65536;
export function shellQuote(value: string): string {
  if (value.includes('\0')) throw new Error(localized($r('app.string.workspace_path_contains_invalid_characters')));
  return "'" + value.replace(/'/g, "'\\''") + "'";
}
export function relativePath(path: string): string {
  if (path.startsWith('/') || path.split('/').some((part: string) => part === '..') || path.includes('\0')) throw new Error(localized($r('app.string.workspace_invalid_relative_path')));
  return path;
}
export function directoryPrelude(directory: string, git: boolean = false): string {
  const target = directory === '~' ? '"$HOME"' : directory.startsWith('~/') ? '"$HOME"/' + shellQuote(directory.slice(2)) : shellQuote(directory.startsWith('-') ? './' + directory : directory || '.');
  let script = 'export GIT_PAGER=cat GIT_TERMINAL_PROMPT=0 GIT_OPTIONAL_LOCKS=0 GIT_LITERAL_PATHSPECS=1\ncd ' + target + ' || exit 1\n';
  if (git) script += 'git rev-parse --is-inside-work-tree >/dev/null 2>&1 || { printf "NERVLET_NOT_REPO"; exit 2; }\n' +
    'up=$(git rev-parse --show-cdup) || exit 1\ncd "./$up" || exit 1\n';
  return script;
}
const GIT: string = 'git --no-pager -c color.ui=false -c core.quotepath=false -c core.fsmonitor=false ';
export function directoryCommand(directory: string, path: string, limit: number, directoriesOnly: boolean = false): string {
  return directoryPrelude(directory) + 'cd ' + shellQuote('./' + relativePath(path)) + ' || exit 1\n' +
    '[ -r . ] && [ -x . ] || { printf %s ' + shellQuote(localized($r('app.string.workspace_permission_denied_when_reading_this_folder'))) + '; exit 1; }\n' +
    'printf "%s\\000" "$PWD"\ncount=0\n' +
    'for entry in .[!.]* ..?* *; do\n' +
    ' [ -e "$entry" ] || [ -L "$entry" ] || continue\n' +
    (directoriesOnly ? ' [ -d "$entry" ] || continue\n' : '') +
    ' count=$((count + 1))\n [ "$count" -le ' + Math.max(1, Math.min(10000, Math.floor(limit))) + ' ] || { printf "more\\000\\000"; break; }\n' +
    ' if [ -d "$entry" ]; then kind=directory; elif [ -L "$entry" ]; then kind=link; elif [ -f "$entry" ]; then kind=file; else kind=other; fi\n' +
    ' printf "%s\\000%s\\000" "$kind" "$entry"\ndone\n';
}
function filePrelude(directory: string, path: string, confined: boolean): string {
  const relative = relativePath(path);
  const root = directoryPrelude(directory);
  if (!confined) return root + 'file=' + shellQuote('./' + relative) + '\n';
  const parts = relative.split('/');
  if (parts.some((part: string) => !part || part === '.'))
    throw new Error(localized($r('app.string.workspace_invalid_relative_file_path')));
  const name = parts.pop()!;
  // Keep the read in the physically resolved workspace and reject linked
  // descendants before reading any bytes requested by a document.
  const parents = parts.map((part: string): string => {
    const folder = shellQuote('./' + part);
    return '[ ! -L ' + folder + ' ] && cd -P ' + folder + ' || exit 1\n';
  }).join('');
  return root + 'cd -P . || exit 1\nroot=$PWD\n' + parents +
    'case "$PWD/" in "${root%/}/"*) ;; *) exit 1;; esac\nfile=' + shellQuote('./' + name) + '\n[ ! -L "$file" ] || exit 1\n';
}
export function documentImageCommand(directory: string, path: string, limit: number): string {
  if (!Number.isInteger(limit) || limit < 1 || limit > DOCUMENT_IMAGE_LIMIT)
    throw new Error(localized($r('app.string.workspace_image_preview_failed')));
  return filePrelude(directory, path, true) + '[ -f "$file" ] && [ -r "$file" ] || exit 1\n' +
    // One extra byte distinguishes a bounded complete image from truncation.
    'head -c ' + (limit + 1) + ' "$file" | base64\n';
}
export function fileCommand(directory: string, path: string, confined: boolean = false): string {
  return filePrelude(directory, path, confined) +
    '[ -f "$file" ] || { printf %s ' + shellQuote(localized($r('app.string.workspace_only_regular_files_can_be_previewed_this_file'))) + '; exit 1; }\n' +
    '[ -r "$file" ] || { printf %s ' + shellQuote(localized($r('app.string.workspace_permission_denied_when_reading_this_file'))) + '; exit 1; }\n' +
    'size=$(wc -c < "$file") || exit 1\nprintf "%s\\000" "$size"\n' +
    'head -c ' + FILE_PREVIEW_BYTES + ' "$file" | base64\n';
}
export function imageChunkCommand(directory: string, path: string, index: number, confined: boolean = false): string {
  return filePrelude(directory, path, confined) + (confined ? '[ -f "$file" ] && [ -r "$file" ] || exit 1\n' : '') +
    'size=$(wc -c < "$file") || exit 1\nprintf "%s\\000" "$size"\n' +
    'dd if="$file" bs=' + IMAGE_PREVIEW_CHUNK + ' skip=' + index + ' count=1 2>/dev/null | base64\n';
}
export interface WorkspaceImageWriter { write(path: string, bytes: Uint8Array): string; }
/** Cheap context read: no working-tree scan and no error panel for ordinary directories. */
export function branchCommand(directory: string): string {
  return directoryPrelude(directory) + 'cd -P . || exit 1\nprintf "%s\\000" "$PWD"\n' +
    '[ "$(git rev-parse --is-inside-work-tree 2>/dev/null)" = true ] || { printf "\\000"; exit 0; }\n' +
    'up=$(git rev-parse --show-cdup) || exit 1\ncd -P "./$up" || exit 1\nprintf "%s\\000" "$PWD"\n' +
    'git symbolic-ref --short -q HEAD 2>/dev/null || git rev-parse --short HEAD 2>/dev/null\n';
}
export function branchesCommand(directory: string): string {
  return directoryPrelude(directory, true) +
    'current=$(git symbolic-ref -q HEAD 2>/dev/null || :)\nhead=$(git rev-parse --verify -q HEAD 2>/dev/null || :)\n' +
    'printf "%s\\000%s\\000" "$current" "$head"\n' +
    GIT + 'for-each-ref --sort=refname --format="%(refname)%00%(symref)%00" refs/heads refs/remotes\n';
}

/** Check the observed checkout again on the remote host; never stash, reset or force. */
export function switchBranchCommand(directory: string, ref: string, currentRef: string, head: string): string {
  const remote = ref.startsWith('refs/remotes/');
  if ((!ref.startsWith('refs/heads/') && !remote) || ref.includes('\0') || ref.endsWith('/HEAD')) throw new Error(localized($r('app.string.workspace_invalid_branch')));
  const target = remote ? ref : ref.slice('refs/heads/'.length);
  return directoryPrelude(directory, true) +
    'git check-ref-format ' + shellQuote(ref) + ' || exit 1\n' +
    'git show-ref --verify --quiet ' + shellQuote(ref) + ' || { printf %s ' + shellQuote(localized($r('app.string.workspace_this_branch_no_longer_exists_refresh_and_try'))) + '; exit 1; }\n' +
    'current=$(git symbolic-ref -q HEAD 2>/dev/null || :)\nhead=$(git rev-parse --verify -q HEAD 2>/dev/null || :)\n' +
    '[ "$current" = ' + shellQuote(currentRef) + ' ] && [ "$head" = ' + shellQuote(head) +
    ' ] || { printf %s ' + shellQuote(localized($r('app.string.workspace_the_working_directory_branch_or_commit_changed_refresh'))) + '; exit 1; }\n' +
    'dirty=$(' + GIT + 'status --porcelain=v1 --untracked-files=normal --ignore-submodules=none) || exit 1\n' +
    '[ -z "$dirty" ] || { printf %s ' + shellQuote(localized($r('app.string.workspace_the_working_directory_has_uncommitted_changes_commit_or'))) + '; exit 1; }\n' +
    GIT + 'switch --no-overwrite-ignore --no-recurse-submodules --no-guess ' + (remote ? '--track ' : '') + '-- ' + shellQuote(target) + '\n';
}
export function statusCommand(directory: string, scope?: DiffScope): string {
  return directoryPrelude(directory, true) + 'printf "%s\\000" "$PWD"\n' +
    'branch=$(git symbolic-ref --short -q HEAD || git rev-parse --short HEAD)\nprintf "%s\\000" "$branch"\n' +
    (scope === 'uncommitted' ?
      'base=$(git rev-parse --verify -q HEAD || git hash-object -t tree --stdin < /dev/null) || exit 1\n' +
      GIT + 'diff --no-ext-diff --no-textconv --name-status -z --find-renames "$base" -- || exit 1\nprintf "\\000"\n' +
      GIT + 'ls-files --others --exclude-standard -z\n' : GIT + 'status --porcelain=v1 -z --untracked-files=all\n');
}
function commitId(hash: string): string {
  if (!/^[0-9a-f]{40,64}$/.test(hash)) throw new Error(localized($r('app.string.workspace_invalid_commit_id'))); return hash;
}
function changePaths(change: GitChange): string {
  return (change.previousPath ? shellQuote(relativePath(change.previousPath)) + ' ' : '') + shellQuote(relativePath(change.path));
}
export function diffCommand(directory: string, change: GitChange, commit?: GitCommit): string {
  let script = directoryPrelude(directory, true);
  const options = '--no-ext-diff --no-textconv --no-color --find-renames ';
  if (change.scope === 'untracked') {
    script += 'file=' + shellQuote('./' + relativePath(change.path)) + '\n' +
      '[ -f "$file" ] || [ -L "$file" ] || { printf %s ' + shellQuote(localized($r('app.string.workspace_this_file_was_deleted_or_cannot_be_previewed'))) + '; exit 1; }\n' +
      GIT + 'diff --no-index ' + options + '-- /dev/null "$file"\ncode=$?\n[ "$code" -le 1 ]\n';
  } else if (commit) {
    script += commit.parents.length > 0 ? GIT + 'diff ' + options + commitId(commit.parents[0]) + ' ' + commitId(commit.hash) + ' -- ' + changePaths(change) :
      GIT + 'show --format= --root ' + options + commitId(commit.hash) + ' -- ' + changePaths(change);
  } else {
    if (change.scope === 'uncommitted') script += 'base=$(git rev-parse --verify -q HEAD || git hash-object -t tree --stdin < /dev/null) || exit 1\n';
    script += GIT + 'diff ' + options + (change.scope === 'staged' ? '--cached ' : change.scope === 'uncommitted' ? '"$base" ' : '') + '-- ' + changePaths(change);
  }
  return script;
}
export function historyCommand(directory: string, limit: number, ref: string, offset: number = 0): string {
  const count = Math.max(1, Math.min(400, Math.floor(limit)));
  return directoryPrelude(directory, true) + 'printf "%s\\000" "$PWD"\n' +
    GIT + 'for-each-ref --format="%(refname)" refs/heads refs/remotes || exit 1\nprintf "\\000"\n' +
    'history_snapshot() {\n' +
    GIT + 'for-each-ref --format="%(refname) %(objectname)" || return 1\n' +
    GIT + 'rev-parse --verify -q HEAD 2>/dev/null || :\n' +
    GIT + 'symbolic-ref -q HEAD 2>/dev/null || :\n}\n' +
    'history_before=$(history_snapshot) || exit 1\nprintf "%s\\000" "$history_before"\n' +
    (ref ? GIT + 'rev-parse --verify ' + shellQuote(ref + '^{commit}') + ' >/dev/null || exit 1\n' : '') +
    GIT + 'log --topo-order --decorate=short -z --format="%H%x00%P%x00%an%x00%at%x00%D%x00%s" -n ' + (count + 1) + ' ' +
    '--skip=' + Math.max(0, Math.floor(offset)) + ' ' + (ref ? shellQuote(ref) : '--all') + ' -- || exit 1\n' +
    'history_after=$(history_snapshot) || exit 1\nprintf "\\000%s" "$history_after"\n';
}
export function commitFilesCommand(directory: string, commit: GitCommit): string {
  return directoryPrelude(directory, true) + (commit.parents.length > 0 ?
    GIT + 'diff --name-status -z --find-renames ' + commitId(commit.parents[0]) + ' ' + commitId(commit.hash) + ' --' :
    GIT + 'diff-tree --root --no-commit-id --name-status -z -r --find-renames ' + commitId(commit.hash) + ' --');
}
export class WorkspaceService implements RemoteDirectorySource {
  private runner?: SshCommandRunner;
  private directory: string;
  private files?: WorkspaceFileSource;
  private images?: WorkspaceImageWriter;
  constructor(runner: SshCommandRunner | undefined, directory: string, files?: WorkspaceFileSource, images?: WorkspaceImageWriter) {
    this.runner = runner; this.directory = directory; this.files = files;
    this.images = images;
  }
  private async read(command: string): Promise<string> {
    if (!this.runner) throw new Error(localized($r('app.string.workspace_ssh_required')));
    const result = await this.runner.run(command);
    if (result.exitCode !== 0) {
      if (result.stderr.includes('NERVLET_NOT_REPO')) throw new Error(localized($r('app.string.workspace_the_current_folder_is_not_a_git_repository')));
      throw new Error(result.stderr.trim().slice(0, 500) || localized($r('app.string.workspace_could_not_read_the_workspace_try_again')));
    }
    return result.stdout;
  }
  async list(path: string, limit: number): Promise<RemoteDirectory> {
    if (this.files) return this.files.list(path, limit);
    return parseDirectoryListing(await this.read(directoryCommand(this.directory, path, limit)), path);
  }
  async directories(directory: string, limit: number): Promise<RemoteDirectory> {
    if (!directory.startsWith('/') && directory !== '~' && !directory.startsWith('~/')) throw new Error(localized($r('app.string.workspace_invalid_remote_directory')));
    const result = parseDirectoryListing(await this.read(directoryCommand(directory, '', limit, true)), '');
    return { path: result.path, more: result.more, entries: result.entries.map((entry: RemoteEntry): RemoteEntry => ({
      name: entry.name, kind: entry.kind, path: (result.path === '/' ? '' : result.path) + '/' + entry.name
    })) };
  }
  async createDirectory(parent: string, name: string): Promise<string> {
    if (!parent.startsWith('/') || /[\r\n\0]/.test(parent)) throw new Error(localized($r('app.string.workspace_invalid_remote_directory')));
    if (!validDirectoryName(name)) throw new Error(localized($r('app.string.workspace_invalid_folder_name')));
    const exists = shellQuote(localized($r('app.string.workspace_a_file_or_folder_with_this_name_already')));
    await this.read(directoryPrelude(parent) + 'folder=' + shellQuote('./' + name) + '\n' +
      'if [ -e "$folder" ] || [ -L "$folder" ]; then printf "%s\\n" ' + exists + ' >&2; exit 1; fi\nmkdir "$folder"\n');
    return parent.replace(/\/+$/, '') + '/' + name;
  }
  private async image(path: string, size: number, current: () => boolean, confined: boolean): Promise<string> {
    if (!this.images) throw new Error(localized($r('app.string.workspace_image_preview_failed')));
    const chunks: string[] = [];
    for (let offset = 0; offset < size; offset += IMAGE_PREVIEW_CHUNK) {
      if (!current()) throw new Error(localized($r('app.string.workspace_remote_read_cancelled_try_again')));
      const result = await this.read(imageChunkCommand(this.directory, path, offset / IMAGE_PREVIEW_CHUNK, confined));
      if (!current()) throw new Error(localized($r('app.string.workspace_remote_read_cancelled_try_again')));
      const split = result.indexOf('\0');
      const chunk = result.slice(split + 1).replace(/\s/g, '');
      if (split < 0 || Number(result.slice(0, split)) !== size ||
        new util.Base64Helper().decodeSync(chunk).length !== Math.min(IMAGE_PREVIEW_CHUNK, size - offset))
        throw new Error(localized($r('app.string.workspace_the_file_changed_while_being_read_try_again')));
      chunks.push(chunk);
    }
    return this.images.write(path, new util.Base64Helper().decodeSync(chunks.join('')));
  }
  async documentImage(path: string, limit: number): Promise<Uint8Array | undefined> {
    if (this.files) return this.files.documentImage?.(path, limit);
    const raw = await this.read(documentImageCommand(this.directory, path, limit));
    const bytes = new util.Base64Helper().decodeSync(raw.replace(/\s/g, ''));
    return bytes.length > 0 && bytes.length <= limit ? bytes : undefined;
  }
  async file(path: string, images: boolean = false, current: () => boolean = (): boolean => true, confined: boolean = false): Promise<RemoteFile> {
    if (this.files) return this.files.file(path, images);
    const raw = await this.read(fileCommand(this.directory, path, confined));
    const split = raw.indexOf('\0');
    const size = Number(raw.slice(0, split));
    const bytes = new util.Base64Helper().decodeSync(raw.slice(split + 1).replace(/\s/g, ''));
    let controls = 0;
    bytes.forEach((byte: number) => { if (byte === 0 || (byte < 9 || (byte > 13 && byte < 32))) controls++; });
    const mime = imagePreviewMime(path);
    const binary = !!mime && mime !== 'image/svg+xml' || bytes.includes(0) || controls > Math.max(2, bytes.length / 100);
    const text = binary ? '' : util.TextDecoder.create('utf-8', { ignoreBOM: true }).decodeToString(bytes);
    const lines = text.split('\n');
    const imageSource = images && mime && size > 0 && size <= IMAGE_PREVIEW_BYTES ? await this.image(path, size, current, confined) : undefined;
    return { path, size, binary, truncated: binary ? false : size > FILE_PREVIEW_BYTES || lines.length > 4000,
      text: lines.slice(0, 4000).join('\n'), imageSource };
  }
  async branches(): Promise<GitBranchChoices> {
    const fields = (await this.read(branchesCommand(this.directory))).split('\0');
    if (fields.length < 3) throw new Error(localized($r('app.string.workspace_branch_list_is_incomplete_try_again')));
    const branches: GitBranchChoice[] = [];
    for (let i = 2; i + 1 < fields.length; i += 2) {
      const ref = fields[i].trim();
      if (fields[i + 1] || (!ref.startsWith('refs/heads/') && !ref.startsWith('refs/remotes/'))) continue;
      const remote = ref.startsWith('refs/remotes/');
      branches.push({ ref, name: ref.slice(remote ? 'refs/remotes/'.length : 'refs/heads/'.length), remote });
    }
    return { currentRef: fields[0], head: fields[1], branches };
  }
  async switchBranch(ref: string, currentRef: string, head: string): Promise<void> {
    await this.read(switchBranchCommand(this.directory, ref, currentRef, head));
  }
  async context(): Promise<WorkspaceContext> {
    if (this.files) return { directory: this.directory, repositoryRoot: '', branch: '' };
    const fields = (await this.read(branchCommand(this.directory))).split('\0');
    if (fields.length < 3 || !fields[0].startsWith('/') || fields[1] && !fields[1].startsWith('/')) throw new Error(localized($r('app.string.workspace_could_not_resolve_the_working_directory')));
    return { directory: this.files ? this.directory : fields[0], repositoryRoot: fields[1], branch: fields[2].trim() };
  }
  async status(scope?: DiffScope): Promise<GitStatus> {
    const raw = await this.read(statusCommand(this.directory, scope));
    const first = raw.indexOf('\0');
    const second = raw.indexOf('\0', first + 1);
    let changes: GitChange[];
    if (scope === 'uncommitted') {
      const fields = raw.slice(second + 1).split('\0');
      const boundary = fields.indexOf('');
      changes = parseCommitFiles(fields.slice(0, boundary).join('\0')).map((change: GitChange): GitChange =>
        ({ id: 'uncommitted:' + change.path, path: change.path, previousPath: change.previousPath, status: change.status, scope: 'uncommitted' }));
      fields.slice(boundary + 1).filter((path: string): boolean => !!path).forEach((path: string): void => {
        changes.push({ id: 'untracked:' + path, path, previousPath: '', status: '?', scope: 'untracked' });
      });
    } else changes = parseStatus(raw.slice(second + 1)).filter((change: GitChange): boolean =>
      scope === 'staged' ? change.scope === 'staged' : scope === 'unstaged' ? change.scope !== 'staged' : true);
    return { root: raw.slice(0, first), branch: raw.slice(first + 1, second), changes };
  }
  async diff(change: GitChange, commit?: GitCommit): Promise<string> {
    const text = await this.read(diffCommand(this.directory, change, commit));
    const lines = text.split('\n');
    if (text.length > 256000 || lines.length > 4000) {
      return lines.slice(0, 4000).join('\n').slice(0, 256000) + localized($r('app.string.workspace_n_n_large_diff_showing_only_the_first'));
    }
    return text;
  }
  async history(limit: number, ref: string, offset: number = 0): Promise<GitHistory> {
    if (ref && !ref.startsWith('refs/heads/') && !ref.startsWith('refs/remotes/')) throw new Error(localized($r('app.string.workspace_invalid_branch')));
    const count = Math.max(1, Math.min(400, Math.floor(limit)));
    for (let attempt = 0; attempt < 2; attempt++) {
      const raw = await this.read(historyCommand(this.directory, count, ref, offset));
      const first = raw.indexOf('\0');
      const second = raw.indexOf('\0', first + 1);
      const third = raw.indexOf('\0', second + 1);
      const last = raw.lastIndexOf('\0');
      if (first < 0 || second < 0 || third < 0 || last <= third) throw new Error(localized($r('app.string.workspace_git_history_is_incomplete_try_again')));
      const snapshot = raw.slice(second + 1, third);
      // A checkout, fetch or rebase during this read must not publish a mixed page.
      if (snapshot !== raw.slice(last + 1)) continue;
      const commits = parseLog(raw.slice(third + 1, last));
      return { root: raw.slice(0, first), refs: raw.slice(first + 1, second).trim().split('\n').filter((s: string) => s.length > 0),
        commits: commits.slice(0, count), more: commits.length > count, snapshot };
    }
    throw new Error(localized($r('app.string.workspace_git_commits_are_changing_refresh_and_try_again')));
  }
  async commitFiles(commit: GitCommit): Promise<GitChange[]> { return parseCommitFiles(await this.read(commitFilesCommand(this.directory, commit))); }
}

export function parseDirectoryListing(raw: string, path: string): RemoteDirectory {
    const fields = raw.split('\0');
    const entries: RemoteEntry[] = []; let more = false;
    for (let i = 1; i + 1 < fields.length; i += 2) {
      if (fields[i] === 'more') { more = true; break; }
      if (!fields[i + 1]) continue;
      entries.push({ name: fields[i + 1], kind: fields[i], path: path ? path + '/' + fields[i + 1] : fields[i + 1] });
    }
    entries.sort((a: RemoteEntry, b: RemoteEntry): number => {
      if ((a.kind === 'directory') !== (b.kind === 'directory')) return a.kind === 'directory' ? -1 : 1;
      return a.name.localeCompare(b.name);
    });
    return { path: fields[0], entries, more };
}
