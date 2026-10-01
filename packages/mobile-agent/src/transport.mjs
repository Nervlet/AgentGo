/** A Fetch-compatible stream over the native HTTPS bridge. Secrets stay in ArkTS. */
export function createNativeFetch(send, scope, { timeoutMs = 180000, idNamespace = '' } = {}) {
  const pending = new Map(); let next = 0;
  const fetch = async (input, init = {}) => {
    const request = new Request(input, init);
    if (request.signal.aborted) throw new DOMException('已停止', 'AbortError');
    const id = scope.runId + '-http-' + idNamespace + (++next);
    const body = request.method === 'GET' || request.method === 'HEAD' ? '' : await request.text();
    if (request.signal.aborted) throw new DOMException('已停止', 'AbortError');
    return new Promise((resolve, reject) => {
      let controller;
      const stream = new ReadableStream({ start(value) { controller = value; }, cancel() { cancel(); } });
      const cancel = () => { send({ ...scope, kind: 'http.cancel', id }); fail(new DOMException('已停止', 'AbortError')); };
      const cleanup = () => { clearTimeout(timer); request.signal.removeEventListener('abort', cancel); pending.delete(id); };
      const fail = error => { cleanup(); reject(error); try { controller.error(error); } catch {} };
      const timer = setTimeout(() => { send({ ...scope, kind: 'http.cancel', id }); fail(new Error('模型请求超时')); }, timeoutMs);
      pending.set(id, { resolve, reject, stream, controller, cleanup, fail, headers: false });
      request.signal.addEventListener('abort', cancel, { once: true });
      send({ ...scope, kind: 'http', id, url: request.url, method: request.method, headers: Object.fromEntries(request.headers), body });
    });
  };
  function receive(value) {
    const p = pending.get(value.id); if (!p) return;
    try {
    if (value.kind === 'http.headers') {
      if (p.headers) return;
      p.headers = true;
      const headers = new Headers(value.headers ?? {});
      // Native HTTP already decompresses the body.
      headers.delete('content-encoding'); headers.delete('content-length');
      p.resolve(new Response([204, 205, 304].includes(value.status) ? null : p.stream, { status: value.status, headers }));
    } else if (value.kind === 'http.chunk') {
      const bytes = Uint8Array.from(atob(value.data), c => c.charCodeAt(0)); p.controller.enqueue(bytes);
    } else if (value.kind === 'http.end') {
      if (!p.headers) { p.fail(new Error('模型响应缺少状态码')); return; }
      p.cleanup(); p.controller.close();
    } else if (value.kind === 'http.error') p.fail(new Error(value.error || '模型连接失败'));
    } catch (error) { p.fail(error); }
  }
  return { fetch, receive, close() { for (const [id, p] of pending) { send({ ...scope, kind: 'http.cancel', id }); p.fail(new DOMException('已停止', 'AbortError')); } } };
}
