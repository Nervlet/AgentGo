import { AgentSnapshot } from '../agent/AgentProtocol';

export function promptSuggestionCompletedRun(snapshot?: AgentSnapshot): string {
  if (!snapshot || snapshot.status !== 'idle' || snapshot.activeRunId || snapshot.lastError || snapshot.history?.after) return '';
  for (let i = snapshot.messages.length - 1; i >= 0; i--) {
    const message = snapshot.messages[i];
    if (message.role === 'user') return '';
    if (message.role === 'assistant' && message.text.trim()) return message.status === 'completed' ? message.runId : '';
  }
  return '';
}

interface PromptSuggestionOffer { runId: string; text: string; }

/** Observe live runs only; keep completed offers per chat without persisting them. */
export class PromptSuggestionFlow {
  private task = '';
  private running = '';
  private epoch = 0;
  private attempted = '';
  private offers = new Map<string, PromptSuggestionOffer>();
  private cancel?: () => void;
  private publish: (text: string) => void;
  constructor(publish: (text: string) => void) { this.publish = publish; }

  cancelPending(): void {
    const cancel = this.cancel;
    if (!cancel) return;
    this.epoch++;
    this.cancel = undefined;
    cancel();
  }

  isOfferedFor(task: string, runId: string): boolean {
    return !!runId && this.task === task && this.offers.get(task)?.runId === runId;
  }

  reset(): void {
    this.cancelPending(); this.offers.clear(); this.running = ''; this.attempted = ''; this.publish('');
  }

  select(task: string): void {
    if (task === this.task) return;
    this.cancelPending(); this.task = task; this.running = ''; this.attempted = '';
    this.publish(this.offers.get(task)?.text ?? '');
  }

  track(task: string, active: string): void {
    if (!active) return;
    const offer = this.offers.get(task);
    if (offer && offer.runId !== active) {
      this.offers.delete(task);
      if (task === this.task) this.publish('');
    }
    if (task === this.task && this.running !== active) {
      this.running = active;
      this.cancelPending();
    }
  }

  finish(task: string, runId: string, eligible: () => boolean,
    generate: (current: () => boolean) => Promise<string | null>, cancel: () => void): void {
    if (task !== this.task || !this.running) return;
    const observed = this.running;
    this.running = '';
    if (observed !== runId || this.attempted === observed || this.isOfferedFor(task, runId) || !eligible()) return;
    this.attempted = observed;
    const epoch = ++this.epoch;
    const current = (): boolean => this.epoch === epoch && eligible();
    this.cancel = cancel;
    Promise.resolve().then((): Promise<string | null> | null => current() ? generate(current) : null).then((value: string | null): void => {
      if (this.epoch !== epoch) return;
      this.cancel = undefined;
      if (current() && typeof value === 'string' && value.length <= 160 && value.trim() && !/[\u0000-\u001f\u007f\u2028\u2029]/.test(value)) {
        const text = value.trim();
        this.offers.set(task, { runId, text });
        this.publish(text);
      }
    }, (): void => { if (this.epoch === epoch) this.cancel = undefined; });
  }
}
