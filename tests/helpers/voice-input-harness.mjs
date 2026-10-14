import { loadEts } from './ets-loader.mjs';

/** Execute the production controller; native speech/permission behavior has its own service tests. */
export function voiceInputHarness(localeState) {
  const calls = { starts: [], cancels: 0, finishes: 0, permissionDenied: false, startError: undefined };
  const timers = new Map(); let nextTimer = 0;
  class VoiceInputService {
    async start(onText, onStatus, requestSettings, onPreview, onLevel) {
      calls.starts.push({ onText, onStatus, requestSettings, onPreview, onLevel });
      if (calls.startError) throw calls.startError;
    }
    requiresPermissionSettings() { return calls.permissionDenied; }
    async cancel() { calls.cancels++; }
    async finish() { calls.finishes++; calls.starts.at(-1)?.onStatus('recognizing'); }
  }
  const presentation = loadEts('entry/src/main/ets/features/chat/model/VoiceInputWaveform.ets', {}, { __testLocaleState: localeState });
  const module = loadEts('entry/src/main/ets/features/chat/service/VoiceInputController.ets', {
    './VoiceInputService': { VoiceInputService },
    '../model/VoiceInputWaveform': presentation
  }, {
    __testLocaleState: localeState,
    setInterval(callback) { const id = ++nextTimer; timers.set(id, callback); return id; },
    clearInterval(id) { timers.delete(id); }
  });
  return { module, calls, timers, presentation };
}
