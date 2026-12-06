import { randomUUID } from 'node:crypto';
import { sendFrame } from './jsonl.mjs';

const actions = ['open', 'snapshot', 'click', 'screenshot'];
const refPattern = /^s\d{1,12}-\d{1,3}$/;
const pngPattern = /^iVBORw0KGgo[A-Za-z0-9+/]*={0,2}$/;

function httpAddress(value) {
  if (typeof value !== 'string' || value.length > 2048 || !/^https?:\/\//i.test(value) || /[\x00-\x20\\]/.test(value)) return false;
  try { const url = new URL(value); return !!url.host && !url.username && !url.password; } catch { return false; }
}

export function browserArgs(args) {
  if (!args || !actions.includes(args.action)) throw Error('Unknown device browser action.');
  if (args.action === 'open') {
    if (args.ref !== undefined || !httpAddress(args.url)) throw Error('Use a valid HTTP or HTTPS page address.');
    return { action: args.action, url: args.url };
  }
  if (args.action === 'click') {
    if (args.url !== undefined || typeof args.ref !== 'string' || !refPattern.test(args.ref)) throw Error('Use a reference from the latest device browser snapshot.');
    return { action: args.action, ref: args.ref };
  }
  if (args.ref !== undefined || args.url !== undefined) throw Error('This action accepts neither a URL nor a reference.');
  return { action: args.action };
}

function browserResult(action, value) {
  if (action === 'snapshot' && typeof value?.title === 'string' && Array.isArray(value.nodes) && value.nodes.length <= 100) {
    const nodes = value.nodes.map(node => {
      if (!node || typeof node.ref !== 'string' || !refPattern.test(node.ref) || typeof node.tag !== 'string' || typeof node.label !== 'string' ||
          typeof node.clickable !== 'boolean') throw Error('Invalid on-device browser snapshot.');
      return { ref: node.ref, tag: node.tag.slice(0, 40), label: node.label.slice(0, 240), clickable: node.clickable };
    });
    return { title: value.title.slice(0, 240), nodes };
  }
  if (action === 'screenshot' && typeof value?.png === 'string' && value.png.length <= 1024 * 1024 &&
      value.png.length % 4 === 0 && pngPattern.test(value.png)) return { png: value.png };
  if (action === 'open' && value?.sent === true && httpAddress(value.url)) return { sent: true, url: value.url };
  if (action === 'click' && value?.sent === true) return { sent: true };
  throw Error('Invalid on-device browser response.');
}

/** A callback belongs to the originating JSONL socket and run, never to a workspace or a reconnect. */
export class DeviceBrowserConnection {
  constructor(socket, timeout = 15000) { this.socket = socket; this.timeout = timeout; this.epoch = 0; this.pending = undefined; }
  bind(sessionId, requestId, subscribed) {
    if (typeof sessionId !== 'string' || typeof requestId !== 'string' ||
        !/^[a-zA-Z0-9_-]{1,100}$/.test(sessionId) || !/^[a-zA-Z0-9_-]{1,160}$/.test(requestId)) return undefined;
    const epoch = this.epoch;
    return async (args, signal) => {
      if (epoch !== this.epoch || this.socket.destroyed || signal.aborted || !subscribed()) throw Error('The on-device browser connection ended.');
      if (this.pending) throw Error('The on-device browser already has a pending request.');
      const input = browserArgs(args);
      const id = randomUUID();
      return new Promise((resolve, reject) => {
        const complete = (error, result) => {
          if (this.pending?.id !== id) return;
          clearTimeout(timer); signal.removeEventListener('abort', cancel); this.pending = undefined;
          if (error) reject(error); else resolve(result);
        };
        const cancel = () => complete(Error('The on-device browser request was cancelled.'));
        const timer = setTimeout(() => complete(Error('The on-device browser did not reply. Check the page before trying another action.')), this.timeout);
        timer.unref?.();
        this.pending = { id, action: input.action, complete, sessionId };
        signal.addEventListener('abort', cancel, { once: true });
        try { sendFrame(this.socket, { v: 3, browser: { id, sessionId, requestId, ...input } }); }
        catch { complete(Error('The on-device browser could not be reached.')); }
      });
    };
  }
  reply(reply) {
    const pending = this.pending;
    if (!pending || pending.id !== reply?.id) return false;
    try {
      if (typeof reply.error === 'string' && reply.result === undefined) pending.complete(Error(reply.error.slice(0, 240)));
      else if (reply.error === undefined) pending.complete(undefined, browserResult(pending.action, reply.result));
      else pending.complete(Error('Invalid on-device browser response.'));
    } catch (error) { pending.complete(error); }
    return true;
  }
  reset() {
    this.epoch++;
    this.pending?.complete(Error('The on-device browser connection ended.'));
  }
}

export function deviceBrowserTool(call) {
  return {
    name: 'device_browser', label: 'On-device browser', exposure: 'codemode',
    description: 'Use the dedicated ArkWeb browser in the foreground AgentGo app. It opens on demand; no manual approval or additional browser installation is needed. Use open with a URL if no page is open. Take a snapshot before clicking and inspect the page again after clicking instead of repeating it. For screenshots, pass the result image block to image() in the current script; never print its data.',
    parameters: { type: 'object', required: ['action'], additionalProperties: false, properties: {
      action: { type: 'string', enum: actions, description: 'Open a web page, inspect visible page text, click one snapshot reference, or take a screenshot.' },
      url: { type: 'string', description: 'HTTP or HTTPS address; open only.' },
      ref: { type: 'string', description: 'Clickable reference from the latest snapshot; click only.' }
    } },
    outputSchema: { type: 'object', properties: {
      url: { type: 'string' }, title: { type: 'string' }, nodes: { type: 'array', items: { type: 'object' } }, sent: { type: 'boolean' },
      image: { type: 'object', description: 'Pass this block to image() to keep the screenshot in the tool result.' }
    } },
    async execute(_callId, args, signal) {
      const result = await call(browserArgs(args), signal);
      if (result.png) {
        const image = { type: 'image', mimeType: 'image/png', data: result.png };
        return { content: [image], structuredContent: { image }, details: {} };
      }
      return { content: [{ type: 'text', text: JSON.stringify(result) }], structuredContent: result, details: {} };
    }
  };
}
