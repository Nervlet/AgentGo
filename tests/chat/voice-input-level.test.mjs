import assert from 'node:assert/strict';
import test from 'node:test';
import { loadEts } from '../helpers/ets-loader.mjs';

const waveform = loadEts('entry/src/main/ets/features/chat/model/VoiceInputWaveform.ets');
const flush = () => new Promise(setImmediate);
function harness() {
  const timers = new Map(), levels = [], queries = [];
  let nextTimer = 0;
  const input = { devices: [{ id: 1 }], amplitude: 0.1, failed: false, pending: undefined };
  const volume = { async getMaxAmplitudeForInputDevice(device) {
    queries.push(device.id);
    if (input.failed) throw Error('Unavailable');
    return input.pending ? await input.pending : input.amplitude;
  } };
  const audio = {
    DEFAULT_VOLUME_GROUP_ID: 0, SourceType: { SOURCE_TYPE_VOICE_RECOGNITION: 1 },
    getAudioManager: () => ({
      getRoutingManager: () => ({ async getPreferredInputDeviceForCapturerInfo(info) {
        assert.equal(info.source, 1); return input.devices;
      } }),
      getVolumeManager: () => ({ getVolumeGroupManagerSync: () => volume })
    })
  };
  const { VoiceInputLevelMonitor } = loadEts('entry/src/main/ets/features/chat/service/VoiceInputLevelMonitor.ets', {
    '@kit.AudioKit': { audio }
  }, { setTimeout(callback, delay) { const id = ++nextTimer; timers.set(id, { callback, delay }); return id; },
    clearTimeout(id) { timers.delete(id); } });
  const monitor = new VoiceInputLevelMonitor();
  return { monitor, input, timers, levels, queries,
    start: () => monitor.start(level => levels.push(level)),
    async tick() { const [id, timer] = timers.entries().next().value; timers.delete(id); timer.callback(); await flush(); } };
}

test('meter reads real amplitude only when started, follows input route changes, and stops polling', async () => {
  const h = harness(); assert.deepEqual(h.queries, []);
  h.start(); await flush(); assert.deepEqual(h.levels, [0.1]);
  h.input.devices = [{ id: 2 }]; h.input.amplitude = 0.65; await h.tick();
  assert.deepEqual(h.queries, [1, 2]); assert.deepEqual(h.levels, [0.1, 0.65]);
  h.monitor.stop(); assert.equal(h.timers.size, 0);
});

test('slow native reads do not overlap and a cancelled read cannot publish into the next recording', async () => {
  const h = harness(); let resolve;
  h.input.pending = new Promise(done => { resolve = done; });
  h.start(); await flush(); assert.equal(h.queries.length, 1); assert.equal(h.timers.size, 0);
  h.monitor.stop(); h.input.pending = undefined; h.input.amplitude = 0.2;
  h.start(); await flush(); resolve(0.9); await flush();
  assert.deepEqual(h.levels, [0.2]); assert.equal(h.timers.size, 1);
  h.monitor.stop();
});

test('an unavailable meter falls back without fake levels, then recovers on a subsequent sample', async () => {
  const h = harness(); h.input.failed = true; h.start(); await flush();
  assert.deepEqual(h.levels, [undefined]); assert.equal([...h.timers.values()][0].delay, 500);
  h.input.failed = false; h.input.amplitude = 0; await h.tick();
  assert.deepEqual(h.levels, [undefined, 0]);
  h.input.amplitude = Number.NaN; await h.tick(); assert.equal(h.levels.at(-1), undefined);
  h.input.devices = []; await h.tick(); assert.equal(h.levels.at(-1), undefined);
  h.monitor.stop();
});

test('waveform responds monotonically to speech strength and decays to silence with bounded history', () => {
  const quiet = waveform.appendVoiceLevel(waveform.emptyVoiceLevels(), 0.0001);
  const soft = waveform.appendVoiceLevel(waveform.emptyVoiceLevels(), 0.01);
  const loud = waveform.appendVoiceLevel(waveform.emptyVoiceLevels(), 0.2);
  assert.equal(quiet.at(-1), 0); assert.ok(soft.at(-1) > 0); assert.ok(loud.at(-1) > soft.at(-1));
  let levels = loud;
  for (let n = 0; n < 40; n++) levels = waveform.appendVoiceLevel(levels, 0);
  assert.equal(levels.length, 18); assert.ok(levels.every(level => level === 0));
  for (const amplitude of [-1, Infinity, Number.NaN, 10]) {
    const level = waveform.appendVoiceLevel(levels, amplitude).at(-1);
    assert.ok(Number.isFinite(level) && level >= 0 && level <= 1);
  }
  assert.equal(waveform.voiceElapsedLabel(0), '0:00'); assert.equal(waveform.voiceElapsedLabel(60), '1:00');
});
