import { Readable } from 'node:stream';
/** Exercises the real HTTP handler without requiring a TCP listener in restricted test environments. */
export function inject(server, path, { method = 'GET', body, token } = {}) {
  return new Promise(resolve => {
    const request = Readable.from(body === undefined ? [] : [Buffer.from(body)]);
    Object.assign(request, { method, url: path, socket: { remoteAddress: '127.0.0.1' },
      headers: { 'content-type': 'application/json', ...(token ? { authorization: 'Bearer ' + token } : {}) } });
    const response = { statusCode: 200, setHeader() {}, end(text) { resolve({ status: this.statusCode, body: JSON.parse(text), text }); } };
    server.emit('request', request, response);
  });
}
