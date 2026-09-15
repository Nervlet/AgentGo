import { FrameCallback, UIContext } from '@kit.ArkUI';

class UpdateCallback extends FrameCallback {
  private update: () => void;
  private afterLayout: boolean;
  constructor(update: () => void, afterLayout: boolean) { super(); this.update = update; this.afterLayout = afterLayout; }
  onFrame(_frameTime: number): void { if (!this.afterLayout) this.update(); }
  onIdle(_timeLeft: number): void { if (this.afterLayout) this.update(); }
}

/** Keep only the latest work for a display frame. Cancellation also invalidates queued callbacks. */
export class FrameUpdate {
  private afterLayout: boolean;
  private pending: boolean = false;
  private generation: number = 0;
  private update: () => void = () => {};
  constructor(afterLayout: boolean = false) { this.afterLayout = afterLayout; }
  request(context: UIContext, update: () => void): void {
    this.update = update;
    if (this.pending) return;
    this.pending = true;
    const generation = this.generation;
    context.postFrameCallback(new UpdateCallback((): void => {
      if (!this.pending || generation !== this.generation) return;
      this.pending = false; this.update();
    }, this.afterLayout));
  }
  cancel(): void { this.pending = false; this.generation++; this.update = () => {}; }
}
