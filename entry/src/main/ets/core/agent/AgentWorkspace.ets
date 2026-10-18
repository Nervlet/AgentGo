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
