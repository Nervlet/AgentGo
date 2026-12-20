export interface TerminalViewport {
  generation: number;
  columns: number;
  viewportY: number;
  baseY: number;
  followOutput: boolean;
  anchor: string;
}

/** In-memory viewport and per-terminal keyboard zoom. SSH connections and output remain owned by SshSessionManager. */
export class TerminalViewStateStore {
  private static views: Map<string, TerminalViewport> = new Map<string, TerminalViewport>();
  private static readonly limit: number = 64;
  private static sizes: Map<string, number> = new Map<string, number>();

  static fontSize(id: string, fallback: number): number { return TerminalViewStateStore.sizes.get(id) ?? fallback; }
  static setFontSize(id: string, size: number): void {
    const sizes = TerminalViewStateStore.sizes;
    sizes.delete(id);
    if (size <= 0) return;
    sizes.set(id, size);
    if (sizes.size > TerminalViewStateStore.limit) {
      for (const key of sizes.keys()) { sizes.delete(key); break; }
    }
  }

  static get(id: string, generation: number): TerminalViewport | undefined {
    const saved = TerminalViewStateStore.views.get(id);
    if (saved?.generation !== generation) return undefined;
    return { generation: saved.generation, columns: saved.columns, viewportY: saved.viewportY,
      baseY: saved.baseY, followOutput: saved.followOutput, anchor: saved.anchor };
  }

  static save(id: string, value: TerminalViewport): void {
    if (!id || !Number.isInteger(value.generation) || value.generation < 0 ||
      !Number.isInteger(value.columns) || value.columns < 2 || value.columns > 10000 ||
      !Number.isInteger(value.viewportY) || value.viewportY < 0 ||
      !Number.isInteger(value.baseY) || value.baseY < value.viewportY ||
      typeof value.followOutput !== 'boolean' || typeof value.anchor !== 'string') return;
    TerminalViewStateStore.views.delete(id);
    TerminalViewStateStore.views.set(id, { generation: value.generation, columns: value.columns,
      viewportY: value.viewportY, baseY: value.baseY, followOutput: value.followOutput, anchor: value.anchor.slice(0, 256) });
    while (TerminalViewStateStore.views.size > TerminalViewStateStore.limit) {
      let oldest: string = '';
      for (const key of TerminalViewStateStore.views.keys()) { oldest = key; break; }
      TerminalViewStateStore.views.delete(oldest);
    }
  }

  static saveJson(id: string, generation: number, value: string): void {
    if (value.length > 4096) return;
    try {
      const viewport = JSON.parse(value) as TerminalViewport;
      if (viewport && viewport.generation === generation) TerminalViewStateStore.save(id, viewport);
    } catch (_) {}
  }

  static remove(id: string): void { TerminalViewStateStore.views.delete(id); TerminalViewStateStore.sizes.delete(id); }
  static clear(): void { TerminalViewStateStore.views.clear(); TerminalViewStateStore.sizes.clear(); }
}
