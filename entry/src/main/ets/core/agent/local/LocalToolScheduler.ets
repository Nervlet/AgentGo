interface ScheduledTool { readOnly: boolean; run: () => Promise<void>; resolve: () => void; reject: (error: Error) => void; }
/** Read-only calls may overlap; mutations form an exclusive FIFO barrier. */
export class LocalToolScheduler {
  private queue: ScheduledTool[] = [];
  private readers: number = 0;
  private writing: boolean = false;
  submit(readOnly: boolean, run: () => Promise<void>): Promise<void> {
    return new Promise<void>((resolve, reject) => {
      this.queue.push({ readOnly, run, resolve, reject }); this.drain();
    });
  }
  private drain(): void {
    while (this.queue.length && !this.writing) {
      const next = this.queue[0];
      if (next.readOnly ? this.readers >= 3 : this.readers > 0) return;
      this.queue.shift();
      if (next.readOnly) this.readers++; else this.writing = true;
      Promise.resolve().then(next.run).then(next.resolve, next.reject).finally(() => {
        if (next.readOnly) this.readers--; else this.writing = false;
        this.drain();
      });
    }
  }
}
