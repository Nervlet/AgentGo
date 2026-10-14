import { localized } from '../../shared/i18n/Localization';
export const LOCAL_WORKSPACE_ROOT: string = '/workspace';
export const LOCAL_TEXT_LIMIT: number = 256 * 1024;
export const LOCAL_IMPORT_LIMIT: number = 50 * 1024 * 1024;
export interface LocalFileEntry { name: string; path: string; directory: boolean; size: number; }
export interface LocalDirectory { path: string; entries: LocalFileEntry[]; total: number; nextOffset?: number; }
export interface LocalFileDocument { path: string; content: string; revision: string; exists: boolean; }
export interface LocalFileMatch { path: string; line?: number; text?: string; directory?: boolean; }
export interface LocalFileSearch { matches: LocalFileMatch[]; truncated: boolean; skipped: number; scanned: number; }

/** All paths are virtual. Native app data is never addressable through this API. */
export function localWorkspacePath(input: string = LOCAL_WORKSPACE_ROOT): string {
  if (!input || input.length > 1024 || /[\u0000-\u001f\\]/.test(input)) throw new Error(localized($r('app.string.workspace_invalid_file_path')));
  const absolute = input.startsWith('/') ? input : LOCAL_WORKSPACE_ROOT + '/' + input;
  const parts = absolute.split('/').filter((part: string): boolean => part.length > 0);
  if (parts[0] !== 'workspace' || parts.some((part: string): boolean => part === '.' || part === '..' ||
    part.startsWith('.agentgo-stage-') || part.length > 255)) throw new Error(localized($r('app.string.workspace_path_must_be_inside_workspace_and_cannot_contain')));
  return '/' + parts.join('/');
}
export function localParent(path: string): string {
  const value = localWorkspacePath(path);
  return value === LOCAL_WORKSPACE_ROOT ? value : value.slice(0, value.lastIndexOf('/'));
}
export function localChild(directory: string, name: string): string {
  if (!name.trim() || name !== name.trim() || name.includes('/') || name.includes('\\')) throw new Error(localized($r('app.string.workspace_enter_a_file_name_without_path_separators')));
  return localWorkspacePath(directory + '/' + name);
}
export function replaceLocalText(content: string, oldText: string, newText: string): string {
  if (!oldText) throw new Error(localized($r('app.string.workspace_text_to_replace_cannot_be_empty')));
  const index = content.indexOf(oldText);
  if (index < 0) throw new Error(localized($r('app.string.workspace_text_to_replace_was_not_found_read_the')));
  if (content.indexOf(oldText, index + 1) >= 0) throw new Error(localized($r('app.string.workspace_multiple_matches_found_provide_more_context')));
  return content.slice(0, index) + newText + content.slice(index + oldText.length);
}
