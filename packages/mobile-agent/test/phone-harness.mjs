import { createPhoneRuntime as productionRuntime } from '../src/runtime.mjs';
import { sqliteBridge } from './sqlite-bridge.mjs';

export function createPhoneRuntime(send, options) {
  const storage = sqliteBridge(); let runtime;
  runtime = productionRuntime(packet => {
    if (['storage', 'projection', 'tool.lookup', 'tool.committed', 'abort.completed', 'durable.ready'].includes(packet.kind)) queueMicrotask(() => {
      try { runtime.receive({ ...packet, kind: 'reply', result: packet.kind === 'storage' ? storage(packet) : packet.kind === 'tool.lookup' ? 'null' : '' }); }
      catch (error) { runtime.receive({ ...packet, kind: 'reply', error: error.message }); }
    });
    send(packet);
  }, options);
  return runtime;
}
