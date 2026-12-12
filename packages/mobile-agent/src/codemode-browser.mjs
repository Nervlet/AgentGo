import wasmBytes from 'quickjs-wasi/quickjs.wasm';
let compiled;
const describeError = error => String(error?.message || error || 'Unknown error').slice(0, 240);
function compileWasm() {
  compiled ??= Promise.resolve().then(() => WebAssembly.compile(wasmBytes)).catch(error => {
    compiled = undefined;
    throw error;
  });
  return compiled;
}

/** Browser host for Pi's unchanged QuickJS worker protocol. A dedicated worker
 * is required: termination must stop infinite loops even without shared memory. */
export class CodemodeSandbox {
  constructor(options) { this.options = options; this.active = new Set(); }
  async close() { for (const stop of this.active) stop(); }
  execute(code, { signal, store = {} } = {}) {
    return new Promise(resolve => {
      const calls = [], output = [], pending = new Map();
      let worker, timer, outputSize = 0, done = false, callCount = 0;
      const finish = (error, value, writes) => {
        if (done) return;
        let storeWrites;
        if (!error) {
          try {
            if (writes?.length > 128000) throw new Error('store limit');
            storeWrites = { set: Object.create(null), delete: [] };
            for (const [key, json] of JSON.parse(writes || '[]')) {
              if (typeof key !== 'string') throw new Error('invalid store key');
              if (json === undefined || json === null) storeWrites.delete.push(key);
              else storeWrites.set[key] = JSON.parse(json);
            }
          } catch { error = { kind: 'sandbox', message: 'Script storage is invalid or exceeds its limit.' }; }
        }
        done = true;
        clearTimeout(timer); signal?.removeEventListener('abort', abort); this.active.delete(abort);
        worker?.terminate(); for (const controller of pending.values()) controller.abort();
        const result = { ok: !error, output, calls };
        if (error) result.error = error;
        else { result.value = value; result.storeWrites = storeWrites; }
        resolve(result);
      };
      const abort = () => finish({ kind: 'aborted', message: 'Script stopped; query the results of tools already submitted.' });
      this.active.add(abort);
      if (signal?.aborted) { abort(); return; }
      signal?.addEventListener('abort', abort, { once: true });
      timer = setTimeout(() => finish({ kind: 'timeout', message: 'Script exceeded 60 seconds; the sandbox was terminated.' }), this.options.timeoutMs);
      const fail = message => finish({ kind: 'sandbox', message });
      const tools = new Map(this.options.tools.map(tool => [tool.name, tool]));
      const globals = new Map(this.options.globals.map(tool => [tool.name, tool]));
      let stage = 'Compiling QuickJS WASM';
      compileWasm().then(wasm => {
        if (done) return;
        stage = 'Creating script Worker';
        worker = new Worker(new URL('codemode-worker.js', location.href));
        worker.onerror = event => fail(`Script sandbox startup or execution failed: ${describeError(event)}`);
        worker.onmessageerror = () => fail('Script sandbox message could not be deserialized.');
        worker.onmessage = async ({ data: message }) => {
          if (done) return;
          try {
            if (message.type === 'output') {
              outputSize += JSON.stringify(message.item).length;
              if (outputSize > 128000 || output.length >= 256) { fail('Script output exceeds its limit; reduce output.'); return; }
              output.push(message.item);
            } else if (message.type === 'call') {
              if (++callCount > 64 || pending.has(message.id)) { fail('Script call limit exceeded.'); return; }
              const controller = new AbortController(); pending.set(message.id, controller);
              const record = { name: message.name, status: 'cancelled', durationMs: 0 }; const started = performance.now();
              if (message.target === 'tool') calls.push(record);
              try {
                const tool = (message.target === 'tool' ? tools : globals).get(message.name);
                if (!tool || typeof message.args !== 'string' || message.args.length > 256000) throw new Error('Invalid script tool arguments.');
                const value = await tool.execute(JSON.parse(message.args), { signal: controller.signal });
                record.status = 'ok';
                if (!done) worker.postMessage({ type: 'result', id: message.id, ok: true, payload: value === undefined ? undefined : JSON.stringify(value) });
              } catch (error) {
                record.status = 'error';
                if (!done) worker.postMessage({ type: 'result', id: message.id, ok: false, payload: JSON.stringify({ name: 'Error', message: error.message }) });
              } finally { record.durationMs = performance.now() - started; pending.delete(message.id); }
            } else if (message.type === 'done') {
              if (message.ok) finish(undefined, message.value === undefined ? undefined : JSON.parse(message.value), message.writes);
              else finish({ kind: 'script', ...JSON.parse(message.error) });
            } else if (message.type === 'crash') fail(message.message);
          } catch { fail('Script sandbox returned invalid data.'); }
        };
        stage = 'Initializing script Worker';
        worker.postMessage({ code, tools: this.options.tools.map(tool => ({ name: tool.name, jsName: tool.name.replace(/[^A-Za-z0-9_$]/g, '_'), description: tool.description })),
          globals: this.options.globals.map(tool => ({ name: tool.name, spread: !!tool.spread })), pendingNamespaces: [], wasm,
          memoryLimitBytes: this.options.memoryLimitBytes, interrupt: new ArrayBuffer(4),
          store: Object.fromEntries(Object.entries(store).map(([key, value]) => [key, JSON.stringify(value)])) });
      }).catch(error => fail(`${stage} failed: ${describeError(error)}`));
    });
  }
}
