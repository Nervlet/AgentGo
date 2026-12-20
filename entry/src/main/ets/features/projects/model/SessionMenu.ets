import { TaskSession, isTaskDraft } from '../../../core/workspace/WorkbenchModels';
import { ProjectNavigationRow } from './ProjectNavigation';

export type SessionCommand = 'pin' | 'unpin' | 'read' | 'unread' | 'rename' | 'regenerate' | 'source' | 'new' |
  'copy' | 'copy-title' | 'copy-path' | 'copy-id' | 'archive';

export interface SessionMenuItem {
  command: SessionCommand;
  label: Resource;
  icon: string;
  enabled: boolean;
}

export interface SessionMenuGroup {
  key: string;
  items: SessionMenuItem[];
}

function item(command: SessionCommand, label: Resource, icon: string, enabled: boolean = true): SessionMenuItem {
  return { command, label, icon, enabled };
}

/** Use an actual final answer ID. An unloaded transcript, tool call or failed turn is not a read receipt. */
export function markableReply(task: TaskSession): string {
  if (task.forkDraft || task.status === 'running' || task.status === 'waiting') return '';
  const last = task.messages[task.messages.length - 1];
  if (!last || last.role !== 'assistant' || last.status !== 'completed' || last.error || last.id.length > 512) return '';
  if (!last.content?.length) return last.text.trim() ? last.id : '';
  for (let i = last.content.length - 1; i >= 0; i--) {
    const block = last.content[i];
    if (block.type === 'thinking' || block.type === 'toolCall') return '';
    if (block.status !== 'failed' && ((block.type === 'text' && !!block.text?.trim()) ||
      (block.type === 'image' && !!(block.data || block.detailRef)))) return last.id;
  }
  return '';
}

export function sessionProjectPath(task: TaskSession): string {
  return task.scope === 'project' ? task.projectDirectory ?? task.directory : '';
}

export function sessionCopyItems(task: TaskSession): SessionMenuItem[] {
  const items = [item('copy-title', $r('app.string.session_menu_title'), 'chat')];
  if (sessionProjectPath(task)) items.push(item('copy-path', $r('app.string.session_menu_path'), 'folder'));
  items.push(item('copy-id', $r('app.string.application_chat_id'), 'key'));
  return items;
}

/** Both input modes use the same actions. Resolve all labels at the point of display. */
export function sessionMenuGroups(row: ProjectNavigationRow, busy: boolean, running: boolean, hasSource: boolean): SessionMenuGroup[] {
  const task = row.task;
  if (!task || task.archived || task.deletion) return [];
  const groups: SessionMenuGroup[] = [];
  const status: SessionMenuItem[] = [];
  if (task.pinned) status.push(item('unpin', $r('app.string.chat_unpin_404'), 'unpin', !busy));
  else if (!isTaskDraft(task)) status.push(item('pin', $r('app.string.chat_pin'), 'pin', !busy));
  if (task.unreadReplyId) status.push(item('read', $r('app.string.session_menu_read'), 'check', !busy));
  else if (!running && markableReply(task)) status.push(item('unread', $r('app.string.session_menu_unread'), 'circle', !busy));
  if (status.length) groups.push({ key: 'status', items: status });

  const edit = [item('rename', $r('app.string.session_menu_rename'), 'edit', !busy)];
  if (!row.group?.host.removed && !task.forkDraft && task.messages.some(message => message.role === 'assistant')) {
    edit.push(item('regenerate', $r('app.string.chat_regenerate_title'), 'refresh', !running && !busy));
  }
  groups.push({ key: 'edit', items: edit });
  const links: SessionMenuItem[] = [];
  if (hasSource) links.push(item('source', $r('app.string.session_menu_source'), 'return'));
  if (task.scope === 'global') links.push(item('new', $r('app.string.session_menu_new_global'), 'chat-plus'));
  else if (row.project && !row.group?.host.removed) links.push(item('new', $r('app.string.wb_same_project'), 'chat-plus'));
  links.push(item('copy', $r('app.string.chat_copy'), 'copy'));
  groups.push({ key: 'links', items: links });
  groups.push({ key: 'archive', items: [item('archive', $r('app.string.chat_archive'), 'archive', !busy && !running)] });
  return groups;
}
