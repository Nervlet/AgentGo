import { AgentRuntime, AgentView } from '../agent/AgentRuntime';
import { AgentSnapshot } from '../agent/AgentProtocol';
import { LocalAgentRuntime } from '../agent/local/LocalAgentRuntime';
import { isGlobalTask, PersistedWorkbench, TaskSession } from '../workspace/WorkbenchModels';
import { sessionDeletionPending } from '../workspace/SessionDeletion';
import { ApplicationWorkbench } from './ApplicationWorkbench';
import { PromptSuggestionPreferences } from './PromptSuggestionPreferences';

const OFFER_TTL_MS = 15 * 60 * 1000;

export function promptSuggestionCompletedRun(snapshot?: AgentSnapshot): string {
  if (!snapshot || snapshot.status !== 'idle' || snapshot.activeRunId || snapshot.lastError || snapshot.history?.after) return '';
  for (let i = snapshot.messages.length - 1; i >= 0; i--) {
    const message = snapshot.messages[i];
    if (message.role === 'user') return '';
    if (message.role === 'assistant' && message.text.trim()) return message.status === 'completed' ? message.runId : '';
  }
  return '';
}

class SuggestionTurn {
  runId: string;
  consumed: boolean = false;
  text: string = '';
  expires: number = -1;
  cancel?: () => void;
  constructor(runId: string) { this.runId = runId; }
}

/** One attempt per observed turn. The application owns jobs; a composer only reads ready offers. */
export class PromptSuggestionFlow {
  private state: ApplicationWorkbench;
  private changed: () => void;
  private turns = new Map<string, SuggestionTurn>();
  private foreground: boolean = true;
  private disposed: boolean = false;
  private stopState: () => void;
  private stopPreferences: () => void;
  private listener: (view: AgentView) => void = (view: AgentView): void => this.observe(view);

  constructor(state: ApplicationWorkbench, changed: () => void) {
    this.state = state; this.changed = changed;
    this.stopState = state.subscribe((workbench: PersistedWorkbench): void => {
      this.turns.forEach((_, id: string) => {
        if (!this.available(workbench.tasks.find((task: TaskSession) => task.id === id))) this.discard(id);
      });
    });
    this.stopPreferences = PromptSuggestionPreferences.subscribe((): void => {
      if (!PromptSuggestionPreferences.enabled()) this.turns.forEach((_, id: string) => this.discard(id));
    });
    AgentRuntime.manager().subscribe(this.listener); LocalAgentRuntime.manager().subscribe(this.listener);
  }

  setForeground(active: boolean): void { this.foreground = active; }

  offer(taskId: string, snapshot?: AgentSnapshot): string {
    const turn = this.turns.get(taskId);
    return turn?.text && turn.runId === promptSuggestionCompletedRun(snapshot) ? turn.text : '';
  }

  private available(task?: TaskSession): boolean {
    return !!task && !task.archived && !task.deletion && !sessionDeletionPending(task.id);
  }

  private discard(id: string): void {
    const turn = this.turns.get(id);
    if (!turn) return;
    this.turns.delete(id);
    if (turn.expires !== -1) clearTimeout(turn.expires);
    turn.cancel?.();
    if (turn.text) this.changed();
  }

  private observe(view: AgentView): void {
    const snapshot = view.snapshot;
    if (this.disposed || !this.state.isReady() || !PromptSuggestionPreferences.enabled() || !snapshot) return;
    const id = view.taskId;
    const turn = this.turns.get(id);
    const active = snapshot.activeRunId;
    if (active) {
      if (turn?.runId === active) return;
      if (turn) this.discard(id);
      if (!this.foreground || !view.connected) return;
      const task = this.state.snapshot().tasks.find((item: TaskSession) => item.id === id);
      if (task && this.available(task) && (isGlobalTask(task) || view.capabilities.includes('session.suggestion')))
        this.turns.set(id, new SuggestionTurn(active));
      return;
    }
    if (!turn || snapshot.history?.after || view.busy || view.synchronizing || view.pendingOperation) return;
    if (promptSuggestionCompletedRun(snapshot) !== turn.runId) { this.discard(id); return; }
    if (turn.consumed) return;
    turn.consumed = true;
    if (!this.foreground || !view.connected || view.queue.some((item) => ['queued', 'sending', 'unknown'].includes(item.status))) return;
    // Let synchronous subscribers apply the accepted prompt (and clear its draft) before admission.
    Promise.resolve().then(() => this.request(id, turn)).catch(() => {});
  }

  private async request(id: string, turn: SuggestionTurn): Promise<void> {
    const current = (): boolean => !this.disposed && this.turns.get(id) === turn;
    if (!current() || !this.foreground) return;
    const state = this.state.snapshot();
    const task = state.tasks.find((item: TaskSession) => item.id === id);
    if (state.selectedTaskId !== id || !task || !this.available(task) || task.draft || task.attachments?.length || task.forkDraft) return;
    const runtime = isGlobalTask(task) ? LocalAgentRuntime.manager() : AgentRuntime.manager();
    turn.cancel = (): void => runtime.cancelPromptSuggestion(id);
    try {
      const value = await runtime.generatePromptSuggestion(task, turn.runId, current);
      if (!current() || typeof value !== 'string' || value.length > 160 || !value.trim() || /[\u0000-\u001f\u007f\u2028\u2029]/.test(value)) return;
      turn.text = value.trim();
      turn.expires = setTimeout((): void => {
        if (!current()) return;
        turn.expires = -1; turn.text = ''; this.changed();
      }, OFFER_TTL_MS);
      this.changed();
    } finally { turn.cancel = undefined; }
  }

  dispose(): void {
    this.disposed = true; this.stopState(); this.stopPreferences();
    AgentRuntime.manager().unsubscribe(this.listener); LocalAgentRuntime.manager().unsubscribe(this.listener);
    this.turns.forEach((_, id: string) => this.discard(id));
  }
}
