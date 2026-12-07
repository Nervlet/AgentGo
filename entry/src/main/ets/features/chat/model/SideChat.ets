import { SideChatTurn } from '../../../core/agent/AgentProtocol';
import { ConversationDisplayMessage } from './ConversationPresentation';

export const SIDE_CHAT_EDITOR_ID: string = 'side-chat-question';
export const SIDE_QUESTION_MAX: number = 4000;
const MAX_TURNS: number = 12;
const MAX_THREADS: number = 12;

export interface SideChatExchange extends SideChatTurn { id: string; }

export interface SideChatView {
  taskId: string; draft: string; question: string; requestId: string;
  turns: SideChatExchange[]; error: string;
}

export function sideChatCommand(draft: string): string | undefined {
  const value = draft.trimStart();
  if (value === '/btw' || value === '/side') return '';
  const match = /^(?:\/btw|\/side)\s+([\s\S]*)$/.exec(value);
  return match ? match[1].trim() : undefined;
}

export function emptySideChat(taskId: string = ''): SideChatView {
  return { taskId, draft: '', question: '', requestId: '', turns: [], error: '' };
}

/** Present the temporary thread through the same transcript as the main conversation. */
export function sideChatTranscript(view: SideChatView): ConversationDisplayMessage[] {
  const messages: ConversationDisplayMessage[] = [];
  view.turns.forEach((turn: SideChatExchange): void => {
    messages.push({ id: turn.id + ':question', role: 'user', text: turn.question, time: '' });
    messages.push({ id: turn.id + ':answer', role: 'assistant', text: turn.answer, time: '', content: [{ type: 'text', text: turn.answer }] });
  });
  if (view.requestId) messages.push({ id: view.requestId + ':question', role: 'user', text: view.question, time: '' });
  return messages;
}

export function sideChatContextTurns(view: SideChatView): SideChatTurn[] {
  return view.turns.slice(-4).map((turn: SideChatExchange): SideChatTurn => ({ question: turn.question, answer: turn.answer }));
}

export class SideChatFlow {
  private threads: Map<string, SideChatView> = new Map<string, SideChatView>();
  private stops: Map<string, () => void> = new Map<string, () => void>();
  private changed: (state: SideChatView) => void;

  constructor(changed: (state: SideChatView) => void) { this.changed = changed; }

  view(id: string): SideChatView { return this.threads.get(id) ?? emptySideChat(id); }

  private update(view: SideChatView): void {
    this.threads.delete(view.taskId);
    this.threads.set(view.taskId, view);
    if (this.threads.size > MAX_THREADS) {
      for (const id of this.threads.keys()) {
        if (id === view.taskId || this.threads.get(id)?.requestId) continue;
        this.threads.delete(id);
        break;
      }
    }
    this.changed(view);
  }

  private copy(id: string): SideChatView {
    const view = this.view(id);
    return { taskId: view.taskId, draft: view.draft, question: view.question, requestId: view.requestId, turns: view.turns, error: view.error };
  }

  draft(id: string, draft: string): void {
    const view = this.copy(id);
    view.draft = draft; view.error = ''; this.update(view);
  }
  error(id: string, error: string): void {
    const view = this.copy(id);
    view.error = error; this.update(view);
  }

  start(id: string, requestId: string, stop: () => void): boolean {
    const view = this.copy(id);
    const question = view.draft.trim();
    if (view.requestId || !question || question.length > SIDE_QUESTION_MAX || question.includes('\u0000')) return false;
    this.stops.set(id, stop);
    view.draft = ''; view.requestId = requestId; view.question = question; view.error = '';
    this.update(view);
    return true;
  }

  current(id: string, requestId: string): boolean { return this.view(id).requestId === requestId; }

  finish(id: string, requestId: string, answer: string | null, error: string = 'failed'): void {
    if (!this.current(id, requestId)) return;
    const view = this.copy(id);
    this.stops.delete(id);
    const text = answer?.trim() ?? '';
    if (text) {
      const turn: SideChatExchange = { id: requestId, question: view.question, answer: text };
      view.turns = view.turns.concat([turn]).slice(-MAX_TURNS);
    } else view.draft = view.draft || view.question;
    view.requestId = ''; view.question = ''; view.error = text ? '' : error;
    this.update(view);
  }

  stop(id: string): void {
    const view = this.view(id);
    if (!view.requestId) return;
    const cancel = this.stops.get(id);
    this.finish(id, view.requestId, null, '');
    cancel?.();
  }

  retain(ids: string[]): void {
    this.threads.forEach((_, id: string) => {
      if (ids.includes(id)) return;
      this.stops.get(id)?.(); this.stops.delete(id); this.threads.delete(id);
    });
  }
}
