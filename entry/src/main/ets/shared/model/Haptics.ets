import { vibrator } from '@kit.SensorServiceKit';

export type HapticKind = 'tap' | 'success' | 'failure';

function hapticDuration(kind: HapticKind): number {
  if (kind === 'failure') return 36;
  return kind === 'success' ? 20 : 12;
}

/** Light confirmation for send, stop and run results; follows the system touch-feedback setting. */
export function haptic(kind: HapticKind): void {
  try {
    vibrator.startVibration({ type: 'time', duration: hapticDuration(kind) }, { usage: 'touch' }).catch((): void => {});
  } catch (_) { /* Devices without a vibrator ignore feedback. */ }
}
