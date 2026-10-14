import { localized } from '../../shared/i18n/Localization';
import { AgentWorkspace } from './AgentProtocol';

export function validAgentWorkspace(value?: AgentWorkspace): boolean {
  if (value === undefined) return true;
  return !!value && value.mode === 'worktree' && typeof value.autoMerge === 'boolean' &&
    [value.sourceCwd, value.sourceRoot, value.root].every((item: string): boolean => typeof item === 'string' &&
      item.startsWith('/') && item.length <= 4096 && !/[\u0000-\u001f]/.test(item)) &&
    [value.branch, value.targetBranch].every((item: string): boolean => typeof item === 'string' && !!item && item.length <= 240) &&
    typeof value.baseCommit === 'string' && /^[a-f0-9]{40,64}$/.test(value.baseCommit) &&
    ['ready', 'working', 'verifying', 'queued', 'merging', 'repairing', 'merged', 'review', 'attention'].includes(value.state) &&
    typeof value.message === 'string' && value.message.length <= 4000 &&
    (value.lastCommit === undefined || /^[a-f0-9]{40,64}$/.test(value.lastCommit)) &&
    (value.lastAction === undefined || ['integrate', 'revert'].includes(value.lastAction));
}

export function copyAgentWorkspace(value?: AgentWorkspace): AgentWorkspace | undefined {
  return value ? { mode: 'worktree', sourceCwd: value.sourceCwd, sourceRoot: value.sourceRoot, root: value.root,
    branch: value.branch, targetBranch: value.targetBranch, baseCommit: value.baseCommit, autoMerge: value.autoMerge,
    state: value.state, message: value.message, lastCommit: value.lastCommit, lastAction: value.lastAction } : undefined;
}

export function workspacePhase(value?: AgentWorkspace): string {
  if (!value) return '';
  if (value.state === 'working') return localized($r('app.string.agent_editing_271'));
  if (value.state === 'verifying') return localized($r('app.string.agent_verifying_272'));
  if (value.state === 'queued') return localized($r('app.string.agent_waiting_to_merge_273'));
  if (value.state === 'merging') return localized($r('app.string.agent_merging_274'));
  if (value.state === 'repairing') return localized($r('app.string.agent_repairing_275'));
  if (value.state === 'merged') return value.lastAction === 'revert' ? localized($r('app.string.agent_reverted_276')) : localized($r('app.string.agent_merged_277'));
  if (value.state === 'review') return localized($r('app.string.agent_awaiting_review_278'));
  if (value.state === 'attention') return localized($r('app.string.agent_needs_attention_279'));
  return localized($r('app.string.agent_isolated_workspace_280'));
}
