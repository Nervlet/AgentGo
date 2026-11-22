import fs from 'node:fs/promises';
import { normalizeSubscription } from './subscription.mjs';
import fsSync from 'node:fs';
import path from 'node:path';
import net from 'node:net';
import { fileURLToPath } from 'node:url';
import { spawn } from 'node:child_process';
import { randomBytes } from 'node:crypto';
import { fetch as proxyFetch, ProxyAgent } from 'undici';
import { ID, MAX_SUBSCRIPTION_BYTES, normalizeConfig, subscriptionNodes, coreConfig, reject } from './config.mjs';

export { NetworkProxyError } from './config.mjs';
const sleep = ms => new Promise(resolve => setTimeout(resolve, ms));
const corePath = fileURLToPath(new URL('../../../../bin/mihomo', import.meta.url));
const quote = text => `'${text.replaceAll("'", "'\\''")}'`;
async function freePort() {
  const server = net.createServer();
  await new Promise((resolve, reject) => { server.once('error', reject); server.listen(0, '127.0.0.1', resolve); });
  const port = server.address().port;
  await new Promise(resolve => server.close(resolve)); return port;
}
async function atomic(file, data) {
  const temporary = file + '.tmp-' + randomBytes(6).toString('hex');
  try { await fs.writeFile(temporary, data, { mode: 0o600, flag: 'wx' }); await fs.rename(temporary, file); }
  finally { await fs.rm(temporary, { force: true }); }
}
async function boundedBody(response, limit) {
  if (!response.ok) { await response.body?.cancel(); reject('SUBSCRIPTION_FETCH_FAILED', `订阅服务返回 HTTP ${response.status}`); }
  const reader = response.body?.getReader(); if (!reader) reject('SUBSCRIPTION_FETCH_FAILED', '订阅服务没有返回内容');
  const chunks = []; let total = 0;
  try { while (true) { const part = await reader.read(); if (part.done) break; total += part.value.length; if (total > limit) reject('SUBSCRIPTION_TOO_LARGE', '订阅内容超过 512 KiB'); chunks.push(part.value); } }
  finally { await reader.cancel().catch(()=>{}); }
  return Buffer.concat(chunks).toString('utf8');
}

/** One instance belongs to the long-lived remote daemon, never to a Pi session. */
export class NetworkProxyService {
  constructor({ directory, executable = corePath, isBusy = () => false, spawnCore = spawn, fetchImpl = fetch, subscriptionParser } = {}) {
    if (!directory) throw Error('A private proxy directory is required');
    this.directory = directory; this.executable = executable; this.isBusy = isBusy;
    this.subscriptionParser = subscriptionParser; this.spawnCore = spawnCore; this.fetchImpl = fetchImpl;
    this.config = { enabled: false, mode: 'rule' }; this.nodes = []; this.state = 'disabled';
    this.child = null; this.connection = null; this.agent = null; this.queue = Promise.resolve(); this.loaded = false; this.loadError = false; this.message = '';
  }
  serialize(task) { const next = this.queue.then(task); this.queue = next.catch(()=>{}); return next; }
  async load() {
    if (this.loaded) return;
    await fs.mkdir(this.directory, { recursive: true, mode: 0o700 }); await fs.chmod(this.directory, 0o700);
    try { const saved = JSON.parse(await fs.readFile(path.join(this.directory, 'settings.json'), 'utf8')); this.config = normalizeConfig(saved); this.config.revision=Number.isSafeInteger(saved.revision)?saved.revision:0; const timestamp = typeof saved.updatedAt === 'string' ? Date.parse(saved.updatedAt) : saved.updatedAt; if (Number.isFinite(timestamp)) this.config.updatedAt = timestamp; this.nodes = this.config.subscriptionContent ? subscriptionNodes(this.config.subscriptionContent) : []; }
    catch (error) { if (error.code !== 'ENOENT') { this.config = { enabled: true, mode: 'rule' }; this.loadError = true; this.message = '代理配置无法读取，请重新保存'; } }
    this.state = this.loadError ? 'error' : this.config.enabled ? 'stopped' : 'disabled'; this.loaded = true;
  }
  available() { try { fsSync.accessSync(this.executable, fsSync.constants.X_OK); return true; } catch { return false; } }
  async status() { await this.load(); return this.snapshot(); }
  snapshot() {
    return { id: ID, enabled: this.config.enabled, mode: this.config.mode, status: this.state,
      proxyRevision:this.config.revision??0,hasSubscriptionUrl:!!this.config.subscriptionUrl,hasSubscriptionContent:!!this.config.subscriptionContent,
      coreAvailable: this.available(), configured: this.nodes.length > 0, version: this.coreVersion || '',
      selectedNode: this.config.selectedNode || this.nodes[0]?.name || '',
      nodes: this.nodes.map(node => ({ name: node.name, type: node.type })),
      ...(this.config.updatedAt ? { updatedAt: this.config.updatedAt } : {}), ...(this.message ? { message: this.message } : {}) };
  }
  configure(input,expectedRevision) { return this.serialize(async () => {
    await this.load(); this.assertRevision(expectedRevision); this.assertIdle();
    const next = normalizeConfig(input, this.config);
    if (input.subscriptionUrl !== undefined && input.subscriptionUrl !== this.config.subscriptionUrl && input.subscriptionContent === undefined) next.subscriptionContent = '';
    if (!next.subscriptionContent && next.subscriptionUrl && next.enabled) next.subscriptionContent = await this.download(next.subscriptionUrl);
    if (next.subscriptionContent) next.subscriptionContent = await normalizeSubscription(next.subscriptionContent, { executable: this.subscriptionParser });
    const nodes = next.subscriptionContent ? subscriptionNodes(next.subscriptionContent) : [];
    if (next.enabled && !nodes.length) reject('SUBSCRIPTION_REQUIRED', '请先添加订阅链接或配置文本');
    if (next.selectedNode && !nodes.some(node => node.name === next.selectedNode)) {
      if (input.selectedNode && input.selectedNode !== this.config.selectedNode) reject('NODE_NOT_FOUND', '所选线路不在当前订阅中');
      next.selectedNode = nodes[0]?.name || '';
    }
    if (!next.selectedNode) next.selectedNode = nodes[0]?.name || '';
    next.updatedAt = Date.now(); next.revision=(this.config.revision??0)+1;
    // Prepare a new core on separate ports first. Failure leaves the working core
    // and persisted subscription untouched. No running task is interrupted.
    let replacement;
    if (next.enabled) replacement = await this.launch(next, nodes);
    try { this.assertIdle(); await atomic(path.join(this.directory, 'settings.json'), JSON.stringify(next)); }
    catch (error) { if (replacement) await this.disposeCore(replacement); throw error; }
    const previous = this.currentCore();
    this.config = next; this.nodes = nodes; this.useCore(replacement); this.loadError = false; this.message = '';
    if (previous) await this.disposeCore(previous);
    return this.snapshot();
  }); }
  assertRevision(expected) {
    if(expected!==undefined&&(!Number.isSafeInteger(expected)||expected!==(this.config.revision??0)))reject('REVISION_CONFLICT','The proxy configuration changed on another device. Refresh before saving.');
  }
  assertIdle() { if (this.isBusy()) reject('PLUGIN_BUSY', '请等待远端运行任务结束后再修改代理配置'); }
  update(expectedRevision) { return this.serialize(async () => {
    await this.load(); this.assertRevision(expectedRevision); this.assertIdle();
    if (!this.config.subscriptionUrl) reject('SUBSCRIPTION_URL_REQUIRED', '文件订阅请重新导入；在线更新需要订阅地址');
    const content = await this.download(this.config.subscriptionUrl);
    return this.replaceSubscription(content);
  }); }
  async replaceSubscription(content) {
    content = await normalizeSubscription(content, { executable: this.subscriptionParser });
    const nodes = subscriptionNodes(content); const next = { ...this.config, subscriptionContent: content, updatedAt: Date.now(), revision:(this.config.revision??0)+1 };
    if (!nodes.some(node=>node.name===next.selectedNode)) next.selectedNode = nodes[0].name;
    const replacement = next.enabled ? await this.launch(next, nodes) : undefined;
    try { this.assertIdle(); await atomic(path.join(this.directory, 'settings.json'), JSON.stringify(next)); }
    catch(error) { if (replacement) await this.disposeCore(replacement); throw error; }
    const previous = this.currentCore(); this.config = next; this.nodes = nodes; this.useCore(replacement); this.loadError = false; this.message = '';
    if (previous) await this.disposeCore(previous); return this.snapshot();
  }
  async download(address) {
    try { const response = await (this.agent ? proxyFetch(address, { dispatcher: this.agent, redirect: 'error', signal: AbortSignal.timeout(20000) }) : this.fetchImpl(address, { redirect: 'error', signal: AbortSignal.timeout(20000) })); return await boundedBody(response, MAX_SUBSCRIPTION_BYTES); }
    catch (error) { if (error.code?.startsWith('SUBSCRIPTION_')) throw error; reject('SUBSCRIPTION_FETCH_FAILED', '远端无法读取订阅，可从本机复制或粘贴配置文本'); }
  }
  prepare() { return this.serialize(() => this.prepareOwned()); }
  async prepareOwned() {
    await this.load();
    if (this.loadError) reject('PROXY_CONFIG_INVALID', '代理配置损坏，任务未开始；请重新保存或明确关闭代理');
    if (!this.config.enabled) return;
    if (!this.child || this.child.exitCode !== null || this.state !== 'ready') {
      const replacement = await this.launch(this.config, this.nodes); const previous = this.currentCore(); this.useCore(replacement); if (previous) await this.disposeCore(previous);
    }
  }
  async launch(config, nodes) {
    if (!this.available()) reject('MIHOMO_MISSING', '远端网络组件尚未就绪，请更新远端组件');
    const connection = { port: await freePort(), controllerPort: await freePort(), username: 'agentgo', password: randomBytes(24).toString('hex'), secret: randomBytes(32).toString('hex') };
    while (connection.controllerPort === connection.port) connection.controllerPort = await freePort();
    const directory = path.join(this.directory, 'core-' + randomBytes(8).toString('hex'));
    await fs.mkdir(directory, { mode: 0o700 });
    await atomic(path.join(directory, 'config.json'), JSON.stringify(coreConfig(config, nodes, connection)));
    let child; const instance = { connection, directory, child: null, agent: null };
    try {
      child = this.spawnCore(process.execPath, [fileURLToPath(new URL('./supervisor.mjs', import.meta.url)), this.executable, '-d', directory, '-f', path.join(directory, 'config.json')], { stdio: ['ignore','ignore','ignore','ipc'], env: { HOME: process.env.HOME || this.directory, PATH: '/usr/local/bin:/usr/bin:/bin' } });
      instance.child = child; let failed = false;
      child.once('error', () => { failed = true; });
      child.once('exit', () => { failed = true; if (this.child === child) { this.state = 'error'; this.message = '代理内核已退出，下次请求将尝试恢复'; } });
      let ready = false; const deadline = Date.now() + 8000;
      for (let attempt = 0; attempt < 60 && !failed && Date.now() < deadline; attempt++) {
        try { const info = await this.api('/version', {}, instance); instance.version = typeof info.version === 'string' ? info.version.slice(0,100) : ''; ready = true; break; } catch { await sleep(100); }
      }
      if (!ready || failed) reject('MIHOMO_START_FAILED', '网络组件启动失败，请更新组件或检查连接配置');
      instance.agent = new ProxyAgent(this.proxyUrl(connection));
      return instance;
    } catch (error) { await this.disposeCore(instance); throw error; }
  }
  currentCore() { return this.child ? { child: this.child, connection: this.connection, directory: this.coreDirectory, agent: this.agent } : null; }
  useCore(instance) { this.child = instance?.child || null; this.connection = instance?.connection || null; this.coreDirectory = instance?.directory; this.agent = instance?.agent || null; this.coreVersion = instance?.version || ''; this.state = instance ? 'ready' : this.config.enabled ? 'stopped' : 'disabled'; }
  proxyUrl(connection = this.connection) { return `http://${connection.username}:${connection.password}@127.0.0.1:${connection.port}`; }
  async api(endpoint, options = {}, instance = this.currentCore()) {
    if (!instance?.connection) reject('PROXY_NOT_READY', '代理尚未启动');
    const response = await this.fetchImpl(`http://127.0.0.1:${instance.connection.controllerPort}${endpoint}`, { ...options, headers: { Authorization: `Bearer ${instance.connection.secret}`, 'Content-Type': 'application/json' }, signal: AbortSignal.timeout(5000), redirect: 'error' });
    if (!response.ok) { await response.body?.cancel(); reject('PROXY_CONTROL_FAILED', '代理管理请求失败'); }
    if (response.status === 204) return {};
    const body = await response.text(); if (body.length > 1024 * 1024) reject('PROXY_CONTROL_FAILED', '代理返回数据过大');
    return body ? JSON.parse(body) : {};
  }
  select(node,expectedRevision) { return this.serialize(async () => {
    await this.load(); this.assertRevision(expectedRevision); if (typeof node !== 'string' || !this.nodes.some(item=>item.name===node)) reject('NODE_NOT_FOUND', '线路不存在');
    await this.prepareOwned();
    if (!this.config.enabled || !this.child) reject('PROXY_NOT_READY', '请先启用代理');
    const previous = this.config.selectedNode;
    await this.api('/proxies/AgentGo', { method: 'PUT', body: JSON.stringify({ name: node }) });
    try { const next = { ...this.config, selectedNode: node, revision:(this.config.revision??0)+1 }; await atomic(path.join(this.directory, 'settings.json'), JSON.stringify(next)); this.config = next; }
    catch(error) { await this.api('/proxies/AgentGo', { method: 'PUT', body: JSON.stringify({ name: previous }) }).catch(()=>{}); throw error; }
    return this.snapshot();
  }); }
  test(node) { return this.serialize(async () => {
    await this.load(); const selected = node || this.config.selectedNode;
    if (!this.nodes.some(item=>item.name===selected)) reject('NODE_NOT_FOUND', '线路不存在');
    await this.prepareOwned();
    if (!this.config.enabled || !this.child) reject('PROXY_NOT_READY', '请先启用代理');
    try { const result = await this.api(`/proxies/${encodeURIComponent(selected)}/delay?timeout=4000&url=${encodeURIComponent('https://www.gstatic.com/generate_204')}`); return { node: selected, delay: Number.isFinite(result.delay) ? result.delay : 0, ok: Number.isFinite(result.delay) && result.delay > 0 }; }
    catch { return { node: selected, delay: 0, ok: false }; }
  }); }
  environment() {
    if (!this.config.enabled) return {};
    if (this.state !== 'ready' || !this.connection) reject('PROXY_NOT_READY', '代理未就绪，任务未开始');
    const url = this.proxyUrl();
    return { HTTP_PROXY: url, HTTPS_PROXY: url, ALL_PROXY: url, http_proxy: url, https_proxy: url, all_proxy: url, NO_PROXY: 'localhost,127.0.0.1,::1', no_proxy: 'localhost,127.0.0.1,::1', NODE_USE_ENV_PROXY: '1',
      AGENTGO_NETWORK_PROXY: path.join(this.directory, 'settings.json'),
      AGENTGO_PROXY_CONTROL: path.join(this.coreDirectory, 'config.json'),
      GIT_SSH_COMMAND: `${quote(process.execPath)} ${quote(fileURLToPath(new URL('./ssh-wrapper.mjs', import.meta.url)))}`,
      GIT_SSH_VARIANT: 'ssh' };
  }
  async fetch(input, init) { await this.prepare(); return this.agent ? proxyFetch(input, { ...init, dispatcher: this.agent }) : this.fetchImpl(input, init); }
  async disposeCore(instance) {
    await instance.agent?.destroy().catch(()=>{});
    const child = instance.child;
    if (child && child.exitCode === null && child.signalCode === null) {
      child.kill('SIGTERM');
      await Promise.race([new Promise(resolve=>child.once('exit',resolve)), sleep(1500)]);
      if (child.exitCode === null && child.signalCode === null) { child.kill('SIGKILL'); await Promise.race([new Promise(resolve=>child.once('exit',resolve)), sleep(500)]); }
    }
    if (instance.directory) await fs.rm(instance.directory, { recursive: true, force: true });
  }
  close() { return this.serialize(async () => { const instance = this.currentCore(); this.useCore(); if (instance) await this.disposeCore(instance); }); }
}
