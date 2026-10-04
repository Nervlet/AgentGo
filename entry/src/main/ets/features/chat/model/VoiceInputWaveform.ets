export const VOICE_WAVEFORM_BARS: number = 18;

export function emptyVoiceLevels(): number[] {
  return new Array<number>(VOICE_WAVEFORM_BARS).fill(0);
}

/** Map linear microphone amplitude to a visible, bounded level with a quiet noise floor. */
export function appendVoiceLevel(previous: number[], amplitude: number): number[] {
  const value = Number.isFinite(amplitude) ? Math.max(0, Math.min(1, amplitude)) : 0;
  const normalized = value > 0 ? Math.max(0, Math.min(1, (20 * Math.log10(value) + 54) / 54)) : 0;
  const last = previous.length > 0 ? previous[previous.length - 1] : 0;
  const smoothed = normalized >= last ? normalized : last * 0.35 + normalized * 0.65;
  const levels = previous.slice(1);
  levels.push(smoothed < 0.015 ? 0 : smoothed);
  return levels;
}

export function voiceElapsedLabel(seconds: number): string {
  return Math.floor(seconds / 60).toString() + ':' + (seconds % 60).toString().padStart(2, '0');
}
