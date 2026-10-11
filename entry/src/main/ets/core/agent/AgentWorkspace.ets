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
  if (value.state === 'working') return '正在修改';
  if (value.state === 'verifying') return '正在验证';
  if (value.state === 'queued') return '等待合入';
  if (value.state === 'merging') return '正在合入';
  if (value.state === 'repairing') return '正在修复';
  if (value.state === 'merged') return value.lastAction === 'revert' ? '已撤销' : '已合入';
  if (value.state === 'review') return '待审核';
  if (value.state === 'attention') return '待处理';
  return '独立工作区';
}
