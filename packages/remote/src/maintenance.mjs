import net from 'node:net';
import { JsonLineDecoder } from './jsonl.mjs';
import { API_VERSION } from './protocol.mjs';

/** Operator-only idle shutdown. Never starts a daemon and never retries a side effect. */
export async function stopDaemon(socketPath, { timeoutMs = 10000 } = {}) {
  const socket = net.createConnection(socketPath);
  const pending = new Map();
  let nextId = 0;
  const rejectPending = error => {
    for (const request of pending.values()) { clearTimeout(request.timer); request.reject(error); }
    pending.clear();
  };
  const decoder = new JsonLineDecoder(frame => {
    const request = pending.get(frame.id);
    if (!request) return;
    clearTimeout(request.timer); pending.delete(frame.id);
    if (frame.error) request.reject(Object.assign(new Error(frame.error.message), { code: frame.error.code }));
    else if (frame.v === 3 && frame.result && typeof frame.result === 'object') request.resolve(frame.result);
    else request.reject(new Error('Invalid remote maintenance response.'));
  }, rejectPending);
  socket.on('data', data => decoder.push(data));
  socket.on('error', rejectPending);
  socket.on('close', () => rejectPending(new Error('Maintenance connection closed before acknowledgement; check service state before retrying.')));
  const request = (method, params) => new Promise((resolve, reject) => {
    const id = 'maintenance-' + (++nextId);
    const timer = setTimeout(() => {
      pending.delete(id); reject(new Error('Maintenance response timed out; check service state before retrying.'));
    }, timeoutMs);
    pending.set(id, { resolve, reject, timer });
    socket.write(JSON.stringify({ v: 3, id, method, params }) + '\n');
  });
  try {
    await new Promise((resolve, reject) => {
      const timer = setTimeout(() => reject(new Error('Remote Agent connection timed out.')), timeoutMs);
      socket.once('connect', () => { clearTimeout(timer); resolve(); });
      socket.once('error', error => { clearTimeout(timer); reject(error); });
    });
    const hello = await request('hello', { protocolVersion: 3, apiVersion: API_VERSION, inspect: true });
    if (hello.protocolVersion !== 3 || !Number.isSafeInteger(hello.pid) || hello.pid <= 0)
      throw new Error('Cannot verify the remote Agent process for maintenance.');
    const result = await request('server.shutdownIfIdle', { maintenance: true, expectedPid: hello.pid });
    if (result.stopping !== true) throw new Error('Remote Agent did not acknowledge shutdown.');
    return result;
  } finally { socket.destroy(); rejectPending(new Error('Maintenance connection closed.')); }
}
