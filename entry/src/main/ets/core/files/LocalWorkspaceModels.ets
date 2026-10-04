export const LOCAL_WORKSPACE_ROOT: string = '/workspace';
export const LOCAL_TEXT_LIMIT: number = 256 * 1024;
export const LOCAL_IMPORT_LIMIT: number = 50 * 1024 * 1024;
export interface LocalFileEntry { name: string; path: string; directory: boolean; size: number; }
export interface LocalDirectory { path: string; entries: LocalFileEntry[]; total: number; nextOffset?: number; }
export interface LocalFileDocument { path: string; content: string; revision: string; exists: boolean; }
export interface LocalFileMatch { path: string; line?: number; text?: string; directory?: boolean; }
export interface LocalFileSearch { matches: LocalFileMatch[]; truncated: boolean; skipped: number; scanned: number; }
export interface LocalTextPreview { text: string; truncated: boolean; }
export function localTextPreview(content: string): LocalTextPreview {
  const text = content.slice(0, 64000).split('\n').slice(0, 4000).join('\n');
  return { text, truncated: text.length < content.length };
}

/** All paths are virtual. Native app data is never addressable through this API. */
export function localWorkspacePath(input: string = LOCAL_WORKSPACE_ROOT): string {
  if (!input || input.length > 1024 || /[\u0000-\u001f\\]/.test(input)) throw new Error('文件路径无效');
  const absolute = input.startsWith('/') ? input : LOCAL_WORKSPACE_ROOT + '/' + input;
  const parts = absolute.split('/').filter((part: string): boolean => part.length > 0);
  if (parts[0] !== 'workspace' || parts.some((part: string): boolean => part === '.' || part === '..' ||
    part.startsWith('.agentgo-stage-') || part.length > 255)) throw new Error('路径必须位于 /workspace 内，不能包含 . 或 ..');
  return '/' + parts.join('/');
}
export function localParent(path: string): string {
  const value = localWorkspacePath(path);
  return value === LOCAL_WORKSPACE_ROOT ? value : value.slice(0, value.lastIndexOf('/'));
}
export function localChild(directory: string, name: string): string {
  if (!name.trim() || name !== name.trim() || name.includes('/') || name.includes('\\')) throw new Error('请输入不含路径分隔符的文件名');
  return localWorkspacePath(directory + '/' + name);
}
export function replaceLocalText(content: string, oldText: string, newText: string): string {
  if (!oldText) throw new Error('要替换的文字不能为空');
  const index = content.indexOf(oldText);
  if (index < 0) throw new Error('未找到要替换的文字，请重新读取文件');
  if (content.indexOf(oldText, index + 1) >= 0) throw new Error('匹配不唯一，请提供更多上下文');
  return content.slice(0, index) + newText + content.slice(index + oldText.length);
}
