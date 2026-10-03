export interface PinchPoint {
  id: number;
  x: number;
  y: number;
}

export interface PinchUpdate {
  phase: 'none' | 'start' | 'update' | 'end';
  scale: number;
  consume: boolean;
}

/** Two stable contacts must change their separation by 10vp before sizing starts.
 * Shared by the native App surface and ArkWeb's supported onTouch path. */
export class PinchTracker {
  private ids: number[] = [];
  private radius: number = 0;
  private scale: number = 1;
  private active: boolean = false;
  private captured: boolean = false;
  private blocked: boolean = false;

  reset(): void {
    this.ids = []; this.radius = 0; this.scale = 1;
    this.active = false; this.captured = false; this.blocked = false;
  }

  /** An external change ends this sequence; remaining fingers must not restart it. */
  cancel(): void {
    this.blocked = true;
    this.ids = []; this.active = false;
  }

  update(points: PinchPoint[], newSequence: boolean = false): PinchUpdate {
    if (newSequence) this.reset();
    const result: PinchUpdate = { phase: 'none', scale: this.scale, consume: this.captured };
    if (points.length === 0) {
      if (this.active) result.phase = 'end';
      this.reset(); return result;
    }
    if (this.blocked) return result;
    if (this.ids.length > 0 && (points.length !== 2 ||
      !this.ids.every((id: number): boolean => points.some((point: PinchPoint): boolean => point.id === id)))) {
      if (this.active) result.phase = 'end';
      this.cancel(); return result;
    }
    if (points.length > 2) { this.blocked = true; return result; }
    if (points.length !== 2) return result;
    if (points.some((point: PinchPoint): boolean => !Number.isFinite(point.x) || !Number.isFinite(point.y)) ||
      points[0].id === points[1].id) return result;
    const radius = Math.hypot(points[0].x - points[1].x, points[0].y - points[1].y) / 2;
    if (!Number.isFinite(radius) || radius < 1) return result;
    if (this.ids.length === 0) {
      this.ids = points.map((point: PinchPoint): number => point.id);
      this.radius = radius; this.captured = true;
      result.consume = true; return result;
    }
    if (!this.active && Math.abs(radius - this.radius) < 5) return result;
    this.scale = radius / this.radius;
    result.phase = this.active ? 'update' : 'start'; result.scale = this.scale;
    this.active = true;
    return result;
  }
}

/** Only contacts whose Down events reached this surface may resize its fonts.
 * A terminal consumes its touch stream so the App never owns those contacts. */
export class PinchTouchTracker {
  private tracker: PinchTracker = new PinchTracker();
  private ids: Set<number> = new Set<number>();

  reset(): void { this.ids.clear(); this.tracker.reset(); }
  cancel(): void { this.tracker.cancel(); }

  update(event: TouchEvent, coordinateScale: number = 1): PinchUpdate {
    if (event.type === TouchType.Cancel) {
      const result = this.tracker.update([]); this.reset(); return result;
    }
    if (event.type === TouchType.Down && event.touches.every((point: TouchObject): boolean =>
      event.changedTouches.some((changed: TouchObject): boolean => changed.id === point.id))) this.reset();
    if (event.type === TouchType.Down) {
      event.changedTouches.forEach((point: TouchObject): void => { this.ids.add(point.id); });
    }
    if (event.type === TouchType.Up) {
      event.changedTouches.forEach((point: TouchObject): void => { this.ids.delete(point.id); });
    }
    // Up can include the released contact in touches on some Web versions.
    const live = event.touches.filter((point: TouchObject): boolean => event.type !== TouchType.Up ||
      !event.changedTouches.some((changed: TouchObject): boolean => changed.id === point.id));
    const local = live.filter((point: TouchObject): boolean => this.ids.has(point.id));
    if (local.length !== live.length) {
      // Mixed terminal/App contacts must not resize either region, even after one lifts.
      const result = this.tracker.update([]); this.tracker.cancel(); return result;
    }
    const result = this.tracker.update(local.map((point: TouchObject): PinchPoint => ({ id: point.id, x: point.x * coordinateScale, y: point.y * coordinateScale })));
    if (live.length === 0) this.reset();
    return result;
  }
}
