import { AgentResource } from '../../../core/agent/AgentProtocol';

export function resourceItems(resources: AgentResource[], kind: string, query: string): AgentResource[] {
  const words = query.trim().toLocaleLowerCase().split(/\s+/).filter((word: string) => !!word);
  return resources.filter((item: AgentResource): boolean => (kind === 'all' || item.kind === kind) &&
    words.every((word: string): boolean => (item.name + ' ' + item.description + ' ' + item.command).toLocaleLowerCase().includes(word)));
}
export function insertResourceCommand(draft: string, command: string): string {
  if (!command.startsWith('/') || /\s/.test(command)) return draft;
  const text = draft.trimStart();
  if (text === command || text.startsWith(command + ' ') || text.startsWith(command + '\n')) return draft;
  return command + ' ' + draft;
}
