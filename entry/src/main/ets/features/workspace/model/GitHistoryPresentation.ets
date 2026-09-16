import { GitCommit } from './RemoteWorkspaceModels';

export interface GitRefLabel { name: string; kind: string; current: boolean; }
/** Decoration is display-only: preserve Git's original commit IDs and ref names for actions. */
export function gitRefLabels(refs: string): GitRefLabel[] {
  const labels: GitRefLabel[] = [];
  refs.split(', ').filter((ref: string) => ref.length > 0).forEach((ref: string) => {
    const current = ref === 'HEAD' || ref.startsWith('HEAD -> ');
    const name = ref.startsWith('HEAD -> ') ? ref.slice(8) : ref.startsWith('tag: ') ? ref.slice(5) : ref;
    labels.push({ name, kind: current ? 'head' : ref.startsWith('tag: ') ? 'tag' : 'branch', current });
  });
  return labels.sort((a: GitRefLabel, b: GitRefLabel): number => Number(b.current) - Number(a.current));
}
export function gitCommitDate(timestamp: number): string {
  const date = new Date(timestamp * 1000);
  if (!Number.isFinite(timestamp) || !Number.isFinite(date.getTime())) return '';
  return date.getFullYear() + '/' + String(date.getMonth() + 1).padStart(2, '0') + '/' + String(date.getDate()).padStart(2, '0');
}
export function gitHistoryRowHeight(commit: GitCommit, fontSize: number = 14): number {
  const scale = Math.max(12, Math.min(20, fontSize)) / 14;
  return Math.max(52, Math.ceil(38 * scale + 14)) + (commit.refs ? Math.ceil(20 * scale + 4) : 0);
}
export function gitHistoryListWidth(width: number): number {
  return width >= 620 ? Math.min(440, Math.max(300, width * 0.44)) : width;
}
