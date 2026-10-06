import fs from 'node:fs/promises';
import path from 'node:path';
import http from 'node:http';
import { randomBytes, timingSafeEqual } from 'node:crypto';
import { McpClient, StdioTransport } from '@earendil-works/pi-mcp';
import { CATALOG_URL, PLUGIN_IDS, embeddedCatalog, validateCatalog, releaseKey, releaseDigest, versionCompare, digest } from './curated-catalog.mjs';
import { atomicJson, installRelease } from './curated-install.mjs';
import { fail } from './errors.mjs';
import { workerEnvironment } from './environment.mjs';
import runtimePackage from '../package.json' with { type: 'json' };

const stateMessages = { downloading: '正在下载', installing: '正在安装依赖', verifying: '正在检查启动', waiting: '等待任务结束', interrupted: '上次操作被中断，请核对后重试' };
const safeError = error => ({ PLUGIN_INTEGRITY_FAILED: '下载校验失败，原版本保留', PLUGIN_DOWNLOAD_FAILED: '下载失败，请检查网络后重试',
  DEPENDENCY_INSTALL_FAILED: '依赖安装或启动检查失败，请检查 Python、解压工具和浏览器系统库；原版本保留', PLUGIN_PLATFORM_UNSUPPORTED: '当前仅支持 macOS ARM64 和 Linux x64' }[error.message] ?? '插件操作失败，原版本和配置保留');
const initial = () => ({ revision: 0, enabled: false, noSandbox: false, installed: null, installedKey: null, previous: null, previousKey: null, latest: null, checkedAt: 0, pending: null, lastError: '' });
export class CuratedPluginService {
  constructor(directory, { isBusy = () => false, environment = () => ({}), fetchImpl = fetch, installer = installRelease, backendFactory, catalogLoader = embeddedCatalog, catalogUrl = CATALOG_URL } = {}) {
    this.directory = directory; this.isBusy = isBusy; this.getEnvironment = environment; this.fetch = fetchImpl; this.installer = installer;
    this.backendFactory = backendFactory; this.catalogLoader = catalogLoader; this.catalogUrl = catalogUrl;
    this.states = new Map(PLUGIN_IDS.map(id => [id, initial()])); this.queues = new Map(); this.backends = new Map(); this.jobs = new Map(); this.installations = new Map();
    this.closed = false; this.activation = false; this.activeCalls = 0; this.leases = new Map(); this.installControllers = new Map(); this.token = randomBytes(32).toString('hex');
  }
  async start() {
    this.catalog = await this.catalogLoader();
    for (const id of PLUGIN_IDS) {
      let state = initial();
      try { state = JSON.parse(await fs.readFile(this.file(id), 'utf8')); }
      catch (error) { if (error.code !== 'ENOENT') throw Error('插件设置读取失败，原文件已保留'); }
      if (state.pending) { state.pending.state = 'interrupted'; state.lastError = stateMessages.interrupted; await atomicJson(this.file(id), state); }
      this.states.set(id, state);
    }
    this.server = http.createServer((request, response) => { void this.http(request, response); });
    await new Promise((resolve, reject) => { this.server.once('error', reject); this.server.listen(0, '127.0.0.1', resolve); });
    this.baseUrl = 'http://127.0.0.1:' + this.server.address().port;
    this.timer = setInterval(() => { void this.tick(); }, 1000); this.timer.unref();
  }
  file(id) { return path.join(this.directory, id, 'settings.json'); }
  state(id) { if (!PLUGIN_IDS.includes(id)) fail('PLUGIN_NOT_FOUND', '找不到这个精选插件'); return this.states.get(id); }
  serial(id, task) {
    const before = this.queues.get(id) ?? Promise.resolve();
    const next = before.then(task), tail = next.catch(() => {}); this.queues.set(id, tail);
    void tail.then(() => { if (this.queues.get(id) === tail) this.queues.delete(id); }); return next;
  }
  checkRevision(state, expected) { if (expected !== undefined && String(state.revision) !== expected) fail('REVISION_CONFLICT', '配置已更新，请重新读取'); }
  async save(id) { await atomicJson(this.file(id), this.state(id)); }
  approved(id) {
    const bundled = this.catalog.plugins.find(entry => entry.id === id), checked = this.state(id).latest;
    return checked && versionCompare(checked.version, bundled.version) >= 0 ? checked : bundled;
  }
  lease(sessionId, active) {
    if (typeof sessionId !== 'string' || !/^[A-Za-z0-9][A-Za-z0-9._-]{0,159}$/.test(sessionId) || typeof active !== 'boolean') fail('INVALID_ARGUMENT', '插件会话标识无效');
    if (active) this.leases.set(sessionId, Date.now() + 45000); else this.leases.delete(sessionId);
    return { ok: true };
  }
  busy() {
    for (const [session, deadline] of this.leases) if (deadline <= Date.now()) this.leases.delete(session);
    return this.activeCalls > 0 || this.leases.size > 0 || this.isBusy();
  }
  async status(id) {
    const state = this.state(id), approved = this.approved(id);
    const compatible = approved.adapter === 1 && versionCompare(approved.minRuntime, runtimePackage.version) <= 0;
    const updateAvailable = compatible && (!state.installed || versionCompare(approved.version, state.installed.version) > 0);
    return { id, enabled: state.enabled, revision: String(state.revision), version: state.installed?.version ?? '', upstreamVersion: state.installed?.upstreamVersion ?? approved.upstreamVersion,
      availableVersion: approved.version, updateAvailable, compatible, checkedAt: state.checkedAt, noSandbox: state.noSandbox,
      state: state.pending?.state ?? (state.installed ? state.enabled ? 'ready' : 'disabled' : 'not-installed'),
      message: state.lastError || stateMessages[state.pending?.state] || (!compatible ? '需要更新 AgentGo' : ''),
      releaseNotes: approved.releaseNotes, rootUser: process.getuid?.() === 0 };
  }
  async checkUpdates() {
    const response = await this.fetch(this.catalogUrl, { signal: AbortSignal.timeout(15000), headers: { Accept: 'application/json' } });
    if (!response.ok) fail('CATALOG_UNAVAILABLE', '精选更新源暂不可用；当前内置版本仍可安装');
    const body = await response.text(); if (body.length > 128000) fail('CATALOG_INVALID', '精选更新清单过大');
    const catalog = validateCatalog(JSON.parse(body));
    for (const entry of catalog.plugins) await this.serial(entry.id, async () => {
      const state = this.state(entry.id), previous = this.approved(entry.id);
      if (versionCompare(entry.version, previous.version) < 0) return;
      if (entry.version === previous.version && releaseDigest(entry) !== releaseDigest(previous)) fail('RELEASE_CHANGED', '同版本发布内容发生变化，已拒绝更新');
      const old = { ...state }; state.latest = entry; state.checkedAt = Date.now();
      try { await this.save(entry.id); } catch (error) { this.states.set(entry.id, old); throw error; }
    });
    return { curatedPlugins: await Promise.all(PLUGIN_IDS.map(id => this.status(id))) };
  }
  async configure(id, { enabled, noSandbox }, expected) {
    return this.serial(id, async () => {
      const state = this.state(id); this.checkRevision(state, expected);
      if (state.pending && state.pending.state !== 'interrupted') fail('PLUGIN_BUSY', '安装完成后再修改设置');
      if (typeof enabled !== 'boolean' || (noSandbox !== undefined && typeof noSandbox !== 'boolean')) fail('INVALID_ARGUMENT', '插件配置无效');
      if (enabled && !state.installed) fail('PLUGIN_NOT_INSTALLED', '请先安装插件');
      if (this.busy()) fail('PLUGIN_BUSY', '任务结束后再修改插件设置');
      if (!enabled) await this.closeBackends(id);
      if (noSandbox !== undefined && noSandbox !== state.noSandbox) await this.closeBackends(id);
      const old = { ...state }; state.enabled = enabled; if (noSandbox !== undefined) state.noSandbox = noSandbox;
      state.revision++; try { await this.save(id); } catch (error) { this.states.set(id, old); throw error; } return this.status(id);
    });
  }
  async install(id, requestId, expected) {
    if (typeof requestId !== 'string' || !/^[A-Za-z0-9._:-]{1,200}$/.test(requestId)) fail('INVALID_ARGUMENT', '安装操作标识无效');
    return this.serial(id, async () => {
      const state = this.state(id); if (state.pending?.requestId === requestId) return this.status(id);
      this.checkRevision(state, expected);
      if (state.pending && state.pending.state !== 'interrupted') fail('PLUGIN_BUSY', '已有安装操作，请等待结束');
      const entry = this.approved(id);
      if (entry.adapter !== 1 || versionCompare(entry.minRuntime, runtimePackage.version) > 0) fail('PLUGIN_INCOMPATIBLE', '请先更新 AgentGo');
      if (id === 'browser-use' && process.getuid?.() === 0 && !state.noSandbox) fail('BROWSER_ROOT_SANDBOX', 'root 无法启用 Chrome 沙箱；请使用普通 SSH 用户，或明确允许无沙箱运行');
      const old = { ...state }; state.pending = { requestId, entry, state: 'downloading' }; state.lastError = ''; state.revision++;
      try { await this.save(id); } catch (error) { this.states.set(id, old); throw error; }
      const controller = new AbortController(); this.installControllers.set(id, controller);
      const operation = this.download(id, entry, controller.signal); this.installations.set(id, operation);
      operation.finally(() => { this.installations.delete(id); this.installControllers.delete(id); }).catch(() => {});
      return this.status(id);
    });
  }
  async download(id, entry, signal) {
    try {
      const directory = path.join(this.directory, id);
      const release = await this.installer(entry, directory, { fetchImpl: this.fetch, signal, environment: this.getEnvironment(), noSandbox: this.state(id).noSandbox,
        progress: phase => { const state = this.state(id); if (state.pending) state.pending.state = phase; } });
      if (this.closed) return;
      this.state(id).pending.directoryKey = path.basename(release); this.state(id).pending.state = 'waiting'; await this.save(id); await this.tick();
    } catch (error) {
      const state = this.state(id);
      if (signal?.aborted && state.pending) { state.pending.state = 'interrupted'; state.lastError = stateMessages.interrupted; }
      else { state.pending = null; state.lastError = safeError(error); }
      await this.save(id);
    }
  }
  async tick() {
    if (this.closed || this.activation || this.busy()) return;
    for (const id of PLUGIN_IDS) {
      const state = this.state(id); if (state.pending?.state !== 'waiting') continue;
      this.activation = true;
      try {
        await this.closeBackends(id);
        if (id === 'browser-use' && state.installed && state.installed.platforms[process.platform + '-' + process.arch].chrome.version !== state.pending.entry.platforms[process.platform + '-' + process.arch].chrome.version) {
          const profiles = path.join(this.directory, id, 'sessions');
          const backup = path.join(this.directory, id, 'profile-backup-' + releaseKey(state.installed));
          await fs.rm(backup, { recursive: true, force: true });
          try { await fs.cp(profiles, backup, { recursive: true }); } catch (error) { if (error.code !== 'ENOENT') throw error; }
        }
        const old = { ...state }; state.previous = state.installed; state.previousKey = state.installedKey;
        state.installed = state.pending.entry; state.installedKey = state.pending.directoryKey;
        if (!old.installed) state.enabled = true;
        state.pending = null; state.lastError = ''; state.revision++;
        try { await this.save(id); } catch (error) { this.states.set(id, old); throw error; }
      } catch (error) { this.state(id).lastError = safeError(error); this.state(id).pending = null; await this.save(id); }
      finally { this.activation = false; }
    }
    for (const [key, value] of this.backends) if (!value.busy && Date.now() - value.usedAt > 10 * 60 * 1000) { this.backends.delete(key); void value.close(); }
  }
  environment() {
    const plugins = PLUGIN_IDS.filter(id => this.state(id).enabled && this.state(id).installed);
    return plugins.length ? { AGENTGO_CURATED_MCP: JSON.stringify({ baseUrl: this.baseUrl, token: this.token, plugins }) } : {};
  }
  async backend(id, sessionId) {
    const state = this.state(id); if (!state.enabled || !state.installed) fail('PLUGIN_DISABLED', '请先安装并启用插件');
    if (typeof sessionId !== 'string' || !/^[A-Za-z0-9][A-Za-z0-9._-]{0,159}$/.test(sessionId)) fail('INVALID_ARGUMENT', '插件会话标识无效');
    if (this.activation || this.closed) fail('PLUGIN_UPDATING', '插件正在切换，请稍后查询');
    const key = id + ':' + sessionId;
    if (this.backends.has(key)) return this.backends.get(key);
    if (this.backends.size >= 8) fail('PLUGIN_CAPACITY', '浏览器会话已满，请等待空闲会话释放');
    const directory = path.join(this.directory, id, 'versions', state.installedKey);
    const session = path.join(this.directory, id, 'sessions', sessionId);
    const value = { busy: 0, usedAt: Date.now(), queue: Promise.resolve(), close: async () => { await value.ready?.then(client => client.close()).catch(() => {}); } };
    this.backends.set(key, value);
    value.ready = (async () => {
      await fs.mkdir(session, { recursive: true, mode: 0o700 });
      if (this.backendFactory) return this.backendFactory(id, sessionId, directory);
      const env = { ...workerEnvironment(), ...this.getEnvironment() };
      if (id === 'web-access') await atomicJson(path.join(session, 'web-search.json'), {
        ...(env.HTTPS_PROXY ? { proxy: env.HTTPS_PROXY, ssrf: { trustEnvProxy: true } } : {}),
        searchRouting: { providers: ['duckduckgo', 'exa'], fallbackOn: ['unsupported', 'transient', 'quota', 'network', 'invalid-response'] } });
      const options = id === 'web-access' ? { command: process.execPath, args: [path.join(directory, 'node_modules/pi-web-access/dist/mcp-cli.js')], cwd: session, env: { ...env, PI_CODING_AGENT_DIR: session } } :
        { command: path.join(directory, '.venv/bin/python'), args: [path.join(directory, 'server.py')], cwd: session,
          env: { ...env, AGENTGO_BROWSER_DATA: session, AGENTGO_BROWSER_EXECUTABLE: path.join(directory, 'browser', state.installed.platforms[process.platform + '-' + process.arch].chrome.executable), AGENTGO_BROWSER_NO_SANDBOX: state.noSandbox ? '1' : '0' } };
      const client = new McpClient({ name: 'AgentGo curated plugins', version: '1', requestTimeoutMs: 90000 });
      await client.connect(new StdioTransport({ ...options, inheritEnv: false, maxMessageBytes: 2 * 1024 * 1024, maxStderrBytes: 4000 }));
      return client;
    })().catch(error => { this.backends.delete(key); throw error; });
    return value;
  }
  async tools(id, sessionId) {
    this.activeCalls++;
    try {
      const backend = await this.backend(id, sessionId); const client = await backend.ready;
      const tools = await client.listTools({ timeoutMs: 20000 }); backend.usedAt = Date.now();
      // These start a second model or arbitrary shell; AgentGo supplies its own model.
      return tools.filter(tool => !['retry_with_browser_use_agent', 'browser_extract_content', 'browser_run_python', 'browser_run_code'].includes(tool.name));
    } finally { this.activeCalls--; }
  }
  async call(id, sessionId, name, args) {
    this.activeCalls++;
    try {
      const backend = await this.backend(id, sessionId); backend.busy++; backend.usedAt = Date.now();
      const operation = backend.queue.then(async () => {
        const client = await backend.ready;
        const tools = await this.tools(id, sessionId);
        if (!tools.some(tool => tool.name === name)) fail('TOOL_NOT_FOUND', '插件不支持此工具');
        const result = await client.callTool(name, args, { timeoutMs: 90000 });
        if (JSON.stringify({ resultJson: JSON.stringify(result) }).length > 900000) fail('PLUGIN_RESULT_TOO_LARGE', '返回过大，请缩小查询或截图范围；不要重复修改');
        return result;
      });
      backend.queue = operation.catch(() => {});
      try { return await operation; } finally { backend.busy--; backend.usedAt = Date.now(); }
    } finally { this.activeCalls--; }
  }
  async startTool(id, sessionId, name, args, requestId) {
    if (typeof requestId !== 'string' || requestId.length < 1 || requestId.length > 200) fail('INVALID_ARGUMENT', '工具操作标识无效');
    const jobId = digest(sessionId + ':' + requestId).slice(0, 32), file = path.join(this.directory, 'jobs', jobId + '.json');
    return this.serial('job:' + jobId, async () => {
    const fingerprint = digest(JSON.stringify({ id, sessionId, name, args }));
    let existing = this.jobs.get(jobId);
    if (!existing) try { existing = JSON.parse(await fs.readFile(file, 'utf8')); if (existing.state === 'running') existing = { ...existing, state: 'interrupted', message: '执行结果未确认，请先核对浏览器状态，不要重复修改' }; } catch (error) { if (error.code !== 'ENOENT') throw error; }
    if (existing) { if (existing.fingerprint !== fingerprint) fail('REQUEST_CONFLICT', '操作标识已用于其他请求'); return { jobId, state: existing.state }; }
    const job = { jobId, id, sessionId, fingerprint, state: 'running' }; await atomicJson(file, job); this.jobs.set(jobId, job);
    void this.call(id, sessionId, name, args).then(result => { job.state = 'completed'; job.result = result; }, () => {
      job.state = 'interrupted'; job.message = '工具执行结果未确认，请先核对网页或浏览器状态，不要重复修改';
    }).finally(async () => { await atomicJson(file, job); this.jobs.delete(jobId); }).catch(() => {});
    return { jobId, state: 'running' };
    });
  }
  async readTool(jobId, sessionId) {
    if (typeof jobId !== 'string' || !/^[a-f0-9]{32}$/.test(jobId)) fail('INVALID_ARGUMENT', '工具任务标识无效');
    let job = this.jobs.get(jobId);
    if (!job) { job = JSON.parse(await fs.readFile(path.join(this.directory, 'jobs', jobId + '.json'), 'utf8')); if (job.state === 'running') job = { ...job, state: 'interrupted', message: '上次执行结果未确认，先核对状态' }; }
    if (job.sessionId !== sessionId) fail('JOB_FORBIDDEN', '不能读取其他会话的浏览器结果');
    const { fingerprint, sessionId: owner, result, ...publicJob } = job; return { ...publicJob, ...(result ? { resultJson: JSON.stringify(result) } : {}) };
  }
  async http(request, response) {
    let rpcId = null;
    try {
      const actual = Buffer.from(request.headers.authorization ?? ''), expected = Buffer.from('Bearer ' + this.token);
      if (actual.length !== expected.length || !timingSafeEqual(actual, expected)) { response.writeHead(401); response.end(); return; }
      if (request.method === 'DELETE') { response.writeHead(200); response.end(); return; }
      if (request.method !== 'POST') { response.writeHead(405); response.end(); return; }
      let raw = ''; for await (const bytes of request) { raw += bytes; if (raw.length > 128000) throw Error('Request too large'); }
      const message = JSON.parse(raw), parts = new URL(request.url, this.baseUrl).pathname.split('/').filter(Boolean);
      rpcId = message.id ?? null;
      const [id, sessionId] = parts.map(decodeURIComponent);
      this.state(id);
      if (message.id === undefined) { response.writeHead(202); response.end(); return; }
      let result;
      if (message.method === 'initialize') result = { protocolVersion: '2025-03-26', capabilities: { tools: {} }, serverInfo: { name: id, version: this.state(id).installed?.upstreamVersion ?? '1' } };
      else if (message.method === 'ping') result = {};
      else if (message.method === 'tools/list') result = { tools: await this.tools(id, sessionId) };
      else if (message.method === 'tools/call') result = await this.call(id, sessionId, message.params.name, message.params.arguments ?? {});
      else throw Error('Unsupported method');
      response.writeHead(200, { 'content-type': 'application/json' }); response.end(JSON.stringify({ jsonrpc: '2.0', id: message.id, result }));
    } catch (error) {
      if (!response.headersSent) response.writeHead(200, { 'content-type': 'application/json' });
      response.end(JSON.stringify({ jsonrpc: '2.0', id: rpcId, error: { code: -32603, message: '插件请求未完成，请先查询状态，不要重复修改' } }));
    }
  }
  async closeBackends(id) { for (const [key, backend] of this.backends) if (key.startsWith(id + ':')) { this.backends.delete(key); await backend.close(); } }
  async close() {
    this.closed = true; clearInterval(this.timer);
    for (const controller of this.installControllers.values()) controller.abort();
    await Promise.allSettled([...this.installations.values()]);
    await Promise.all(PLUGIN_IDS.map(id => this.closeBackends(id)));
    this.server?.closeAllConnections(); await new Promise(resolve => this.server ? this.server.close(resolve) : resolve());
  }
}
