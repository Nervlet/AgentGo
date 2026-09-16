import { createPhoneRuntime } from './runtime.mjs';
const runtime = createPhoneRuntime(value => globalThis.agentgoNative.post(JSON.stringify(value)));
globalThis.fetch = runtime.fetch;
globalThis.agentgo = { receive: value => runtime.receive(value) };
globalThis.agentgoNative.post(JSON.stringify({ kind: 'ready' }));
