import { audio } from '@kit.AudioKit';

/** Reads the active input's level without opening another microphone or retaining audio. */
export class VoiceInputLevelMonitor {
  private generation: number = 0;
  private timer: number = -1;

  start(onLevel: (amplitude: number | undefined) => void): void {
    this.stop();
    const generation = this.generation;
    try {
      const manager = audio.getAudioManager();
      const routing = manager.getRoutingManager();
      const volume = manager.getVolumeManager().getVolumeGroupManagerSync(audio.DEFAULT_VOLUME_GROUP_ID);
      this.sample(generation, routing, volume, onLevel);
    } catch (_) {
      onLevel(undefined);
    }
  }

  stop(): void {
    this.generation += 1;
    if (this.timer !== -1) clearTimeout(this.timer);
    this.timer = -1;
  }

  private async sample(generation: number, routing: audio.AudioRoutingManager, volume: audio.AudioVolumeGroupManager,
    onLevel: (amplitude: number | undefined) => void): Promise<void> {
    let delay = 100;
    try {
      // Resolve the current route on each sample, including a headset connected mid-recording.
      const devices = await routing.getPreferredInputDeviceForCapturerInfo({
        source: audio.SourceType.SOURCE_TYPE_VOICE_RECOGNITION, capturerFlags: 0
      });
      if (generation !== this.generation) return;
      const level = devices.length > 0 ? await volume.getMaxAmplitudeForInputDevice(devices[0]) : undefined;
      if (generation !== this.generation) return;
      onLevel(level !== undefined && Number.isFinite(level) ? Math.max(0, Math.min(1, level)) : undefined);
    } catch (_) {
      if (generation !== this.generation) return;
      onLevel(undefined);
      delay = 500;
    }
    if (generation !== this.generation) return;
    // Schedule after completion so slow native calls cannot overlap or accumulate.
    this.timer = setTimeout((): void => {
      this.timer = -1;
      this.sample(generation, routing, volume, onLevel);
    }, delay);
  }
}
