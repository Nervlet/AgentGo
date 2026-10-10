import fs from 'node:fs/promises';
import path from 'node:path';
import http from 'node:http';
import { randomBytes, timingSafeEqual } from 'node:crypto';
import { McpClient, StdioTransport } from '@earendil-works/pi-mcp';
import { PLUGIN_IDS, embeddedCatalog, validateCatalog, releaseKey, releaseDigest, digest } from './curated-catalog.mjs';
import { atomicJson, installRelease } from './curated-install.mjs';
import { fail } from './errors.mjs';
import { workerEnvironment } from './environment.mjs';
import { curatedErrorMessage, curatedFailure, CURATED_FAILURE_STAGES } from './curated-diagnostics.mjs';

const stateMessages = { downloading: '正在准备插件', installing: '正在安装依赖', verifying: '正在检查启动', waiting: '正在启用插件', interrupted: '上次操作被中断，请核对后重试' };
const safeError = curatedErrorMessage;
const initial = () => ({ revision: 0, enabled: false, noSandbox: false, installed: null, installedKey: null, previous: null, previousKey: null, attemptedDigest: '', pending: null, lastError: '', failure: null });
export class CuratedPluginService {
  constructor(directory, { isBusy = () => false, sessionInfo = () => ({}), environment = () => ({}), prepare = async () => {}, fetchImpl = fetch, installer = installRelease, backendFactory, catalogLoader = embeddedCatalog } = {}) {
    this.directory = directory; this.isBusy = isBusy; this.getEnvironment = environment; this.fetch = fetchImpl; this.installer = installer;
    this.sessionInfo = sessionInfo;
    this.backendFactory = backendFactory; this.catalogLoader = catalogLoader; this.prepare = prepare;
    this.states = new Map(PLUGIN_IDS.map(id => [id, initial()])); this.queues = new Map(); this.backends = new Map(); this.jobs = new Map(); this.installations = new Map();
    this.closed = false; this.activation = false; this.activeCalls = 0; this.leases = new Map(); this.installControllers = new Map(); this.token = randomBytes(32).toString('hex');
    this.versions = new Map(); this.bindings = new Map(); this.activeRequests = new Map(); this.activating = new Set();
  }
  async start() {
    this.catalog = validateCatalog(await this.catalogLoader());
    for (const id of PLUGIN_IDS) {
      let state = initial();
      try {
        const saved = JSON.parse(await fs.readFile(this.file(id), 'utf8'));
        for (const key of Object.keys(state)) if (Object.hasOwn(saved, key)) state[key] = saved[key];
      }
      catch (error) { if (error.code !== 'ENOENT') throw Error('插件设置读取失败，原文件已保留'); }
      if (state.pending) {
        let ready = false;
        if (state.pending.state === 'waiting' && releaseDigest(state.pending.entry) === releaseDigest(this.catalog.plugins.find(entry => entry.id === id)) && /^[A-Za-z0-9._-]+$/.test(state.pending.directoryKey ?? '')) {
          try { ready = (await fs.readFile(path.join(this.directory, id, 'versions', state.pending.directoryKey, '.ready'), 'utf8')).trim() === releaseDigest(state.pending.entry); } catch {}
        }
        if (!ready) { state.pending.state = 'interrupted'; state.lastError = stateMessages.interrupted; await atomicJson(this.file(id), state); }
      }
      this.states.set(id, state);
      if (state.installed) this.remember(id, state.installed, state.installedKey);
      if (state.previous) this.remember(id, state.previous, state.previousKey);
    }
    this.server = http.createServer((request, response) => { void this.http(request, response); });
    await new Promise((resolve, reject) => { this.server.once('error', reject); this.server.listen(0, '127.0.0.1', resolve); });
    this.baseUrl = 'http://127.0.0.1:' + this.server.address().port;
    await this.tick();
    this.timer = setInterval(() => { this.tick().catch(() => {}); }, 1000); this.timer.unref();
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
  approved(id) { this.state(id); return this.catalog.plugins.find(entry => entry.id === id); }
  remember(id, entry, directoryKey) {
    const version = { id, entry, directoryKey };
    this.versions.set(id + ':' + directoryKey, version); return version;
  }
  sessionActive(sessionId) {
    const deadline = this.leases.get(sessionId);
    if (deadline && deadline <= Date.now()) this.leases.delete(sessionId);
    return this.leases.has(sessionId) || this.sessionInfo(sessionId).active === true;
  }
  blockers(id) {
    const sessions = new Set();
    for (const value of this.backends.values()) {
      if (value.id !== id) continue;
      const binding = this.bindings.get(id + ':' + value.sessionId);
      if (value.busy || (binding?.used && binding.directoryKey === value.directoryKey && this.sessionActive(value.sessionId))) sessions.add(value.sessionId);
    }
    for (const [key, count] of this.activeRequests) if (count && key.startsWith(id + ':')) sessions.add(key.slice(id.length + 1));
    return [...sessions].map(sessionId => ({ sessionId, title: this.sessionInfo(sessionId).title || sessionId }));
  }
  engineChanges(state) {
    const platform = process.platform + '-' + process.arch;
    return !!state.installed && !!state.pending && state.installed.platforms[platform]?.chrome?.version !== state.pending.entry.platforms[platform]?.chrome?.version;
  }
  requestActive(id, sessionId, delta) {
    this.activeCalls += delta;
    const key = id + ':' + sessionId, count = (this.activeRequests.get(key) ?? 0) + delta;
    if (count) this.activeRequests.set(key, count); else this.activeRequests.delete(key);
  }
  lease(sessionId, active) {
    if (typeof sessionId !== 'string' || !/^[A-Za-z0-9][A-Za-z0-9._-]{0,159}$/.test(sessionId) || typeof active !== 'boolean') fail('INVALID_ARGUMENT', '插件会话标识无效');
    if (active) {
      if (!this.sessionActive(sessionId)) for (const [key, value] of this.bindings) if (value.sessionId === sessionId) this.bindings.delete(key);
      this.leases.set(sessionId, Date.now() + 45000);
    }
    else {
      this.leases.delete(sessionId);
      for (const [key, value] of this.bindings) if (value.sessionId === sessionId && !this.sessionInfo(sessionId).active) this.bindings.delete(key);
    }
    return { ok: true };
  }
  busy() {
    for (const [session, deadline] of this.leases) if (deadline <= Date.now()) this.leases.delete(session);
    return this.activeCalls > 0 || this.leases.size > 0 || this.isBusy();
  }
  async status(id) {
    const state = this.state(id);
    const blockingSessions = id === 'browser-use' && state.pending?.state === 'waiting' && this.engineChanges(state) ? this.blockers(id) : [];
    return { id, enabled: state.enabled, revision: String(state.revision), installed: !!state.installed, noSandbox: state.noSandbox,
      state: state.pending?.state ?? (state.installed ? state.enabled ? 'ready' : 'disabled' : 'not-installed'),
      message: state.lastError || (blockingSessions.length ? '等待浏览器任务结束' : stateMessages[state.pending?.state]) || '', blockingSessions,
      rootUser: process.getuid?.() === 0, failure: state.failure ?? undefined };
  }
  async configure(id, { enabled, noSandbox }, expected) {
    return this.serial(id, async () => {
      const state = this.state(id); this.checkRevision(state, expected);
      if (state.pending && state.pending.state !== 'interrupted') fail('PLUGIN_BUSY', '安装完成后再修改设置');
      if (typeof enabled !== 'boolean' || (noSandbox !== undefined && typeof noSandbox !== 'boolean')) fail('INVALID_ARGUMENT', '插件配置无效');
      if (enabled && !state.installed) fail('PLUGIN_NOT_INSTALLED', '请先安装插件');
      if (this.blockers(id).length) fail('PLUGIN_BUSY', '正在使用此插件的任务结束后再修改设置');
      this.activating.add(id);
      try {
        if (!enabled || (noSandbox !== undefined && noSandbox !== state.noSandbox)) await this.closeBackends(id);
        const old = { ...state }; state.enabled = enabled; if (noSandbox !== undefined) state.noSandbox = noSandbox;
        state.revision++; try { await this.save(id); } catch (error) { this.states.set(id, old); throw error; } return this.status(id);
      } finally { this.activating.delete(id); }
    });
  }
  async install(id, requestId, expected) {
    if (typeof requestId !== 'string' || !/^[A-Za-z0-9._:-]{1,200}$/.test(requestId)) fail('INVALID_ARGUMENT', '安装操作标识无效');
    return this.serial(id, async () => {
      const state = this.state(id); if (state.pending?.requestId === requestId) return this.status(id);
      this.checkRevision(state, expected);
      if (state.pending && state.pending.state !== 'interrupted') fail('PLUGIN_BUSY', '已有安装操作，请等待结束');
      const entry = this.approved(id);
      if (id === 'browser-use' && process.getuid?.() === 0 && !state.noSandbox) fail('BROWSER_ROOT_SANDBOX', 'root 无法启用 Chrome 沙箱；请使用普通 SSH 用户，或明确允许无沙箱运行');
      const old = { ...state }; state.pending = { requestId, entry, state: 'downloading', stage: 'prepare' }; state.attemptedDigest = releaseDigest(entry); state.lastError = ''; state.failure = null; state.revision++;
      try { await this.save(id); } catch (error) { this.states.set(id, old); throw error; }
      const controller = new AbortController(); this.installControllers.set(id, controller);
      const operation = this.download(id, entry, controller.signal); this.installations.set(id, operation);
      operation.finally(() => { this.installations.delete(id); this.installControllers.delete(id); }).catch(() => {});
      return this.status(id);
    });
  }
  async download(id, entry, signal) {
    try {
      await this.prepare(); signal.throwIfAborted();
      const directory = path.join(this.directory, id);
      const release = await this.installer(entry, directory, { fetchImpl: this.fetch, signal, environment: this.getEnvironment(), noSandbox: this.state(id).noSandbox,
        progress: phase => { const state = this.state(id); if (state.pending) state.pending.state = phase; },
        diagnosticStage: phase => { const state = this.state(id); if (state.pending && CURATED_FAILURE_STAGES.includes(phase)) state.pending.stage = phase; } });
      if (this.closed) return;
      this.state(id).pending.directoryKey = path.basename(release); this.state(id).pending.state = 'waiting'; await this.save(id); await this.tick();
    } catch (error) {
      const state = this.state(id);
      if (signal?.aborted && state.pending) { state.pending.state = 'interrupted'; state.lastError = stateMessages.interrupted; }
      else { const stage = state.pending?.stage ?? 'prepare'; state.failure = curatedFailure(error, stage); state.pending = null; state.lastError = safeError(error, stage); }
      await this.save(id);
    }
  }
  tick() {
    if (this.closed) return Promise.resolve();
    if (this.tickOperation) return this.tickOperation;
    const operation = this.activate().then(() => this.align()); this.tickOperation = operation;
    void operation.finally(() => { if (this.tickOperation === operation) this.tickOperation = null; }).catch(() => {});
    return operation;
  }
  async align() {
    for (const id of PLUGIN_IDS) {
      if (this.closed) return;
      const state = this.state(id), desired = releaseDigest(this.approved(id));
      if (!state.installed || releaseDigest(state.installed) === desired || state.attemptedDigest === desired ||
        (state.pending && state.pending.state !== 'interrupted')) continue;
      // Prepare in the background; existing tasks keep their captured installation.
      try { await this.install(id, 'bundled-' + desired); }
      catch (error) {
        await this.serial(id, async () => {
          const current = this.state(id);
          if (this.closed || (current.pending && current.pending.state !== 'interrupted')) return;
          this.state(id).attemptedDigest = desired; this.state(id).lastError = safeError(error, 'prepare');
          this.state(id).failure = curatedFailure(error, 'prepare'); await this.save(id);
        });
      }
    }
  }
  async activate() {
    this.activation = true;
    try {
      for (const [key, value] of this.bindings) if (!this.sessionActive(value.sessionId)) this.bindings.delete(key);
      for (const id of PLUGIN_IDS) await this.serial(id, async () => {
        const state = this.state(id); if (state.pending?.state !== 'waiting') return;
        const engineChange = id === 'browser-use' && this.engineChanges(state);
        if (engineChange && this.blockers(id).length) return;
        try {
          if (engineChange) {
            this.activating.add(id);
            await this.closeBackends(id);
            const profiles = path.join(this.directory, id, 'sessions');
            const backup = path.join(this.directory, id, 'profile-backup-' + releaseKey(state.installed));
            try { await fs.cp(profiles, backup, { recursive: true }); } catch (error) { if (error.code !== 'ENOENT') throw error; }
          }
          const next = { ...state, previous: state.installed, previousKey: state.installedKey,
            installed: state.pending.entry, installedKey: state.pending.directoryKey, enabled: state.installed ? state.enabled : true,
            pending: null, lastError: '', failure: null, revision: state.revision + 1 };
          await atomicJson(this.file(id), next);
          this.remember(id, next.installed, next.installedKey); this.states.set(id, next);
        } catch (error) { state.lastError = safeError(error, 'activate'); state.failure = curatedFailure(error, 'activate'); state.pending = null; await this.save(id); }
        finally { this.activating.delete(id); }
      });
      for (const [key, value] of this.backends) if (!value.busy && !this.sessionActive(value.sessionId) && Date.now() - value.usedAt > 10 * 60 * 1000) {
        this.backends.delete(key); await value.close();
      }
      for (const [key, value] of [...this.versions]) {
        const state = this.state(value.id);
        if ([state.installedKey, state.previousKey, state.pending?.directoryKey].includes(value.directoryKey) ||
          [...this.bindings.values(), ...this.backends.values()].some(item => item.id === value.id && item.directoryKey === value.directoryKey)) continue;
        // Stop accepting new references before asynchronously removing the files.
        this.versions.delete(key);
        try { await fs.rm(path.join(this.directory, value.id, 'versions', value.directoryKey), { recursive: true, force: true }); }
        catch { this.versions.set(key, value); }
      }
    } finally { this.activation = false; }
  }
  environment(sessionId) {
    if (sessionId) for (const [key, value] of this.bindings) if (value.sessionId === sessionId) this.bindings.delete(key);
    const plugins = PLUGIN_IDS.filter(id => this.state(id).enabled && this.state(id).installed).map(id => {
      const state = this.state(id), version = this.versions.get(id + ':' + state.installedKey);
      if (sessionId) this.bindings.set(id + ':' + sessionId, { ...version, sessionId });
      return { id, directoryKey: state.installedKey };
    });
    return plugins.length ? { AGENTGO_CURATED_MCP: JSON.stringify({ baseUrl: this.baseUrl, token: this.token, plugins }) } : {};
  }
  async backend(id, sessionId, directoryKey) {
    const state = this.state(id); if (!state.enabled || !state.installed) fail('PLUGIN_DISABLED', '请先安装并启用插件');
    if (typeof sessionId !== 'string' || !/^[A-Za-z0-9][A-Za-z0-9._-]{0,159}$/.test(sessionId)) fail('INVALID_ARGUMENT', '插件会话标识无效');
    if (this.activating.has(id) || this.closed) fail('PLUGIN_UPDATING', '插件正在切换，请稍后查询');
    const key = id + ':' + sessionId;
    const binding = this.bindings.get(key);
    if (directoryKey && binding && directoryKey !== binding.directoryKey) fail('PLUGIN_SESSION_CHANGED', '插件会话已进入新的任务，请重新读取');
    const version = binding ?? this.versions.get(id + ':' + (directoryKey ?? state.installedKey));
    if (!version) fail('PLUGIN_VERSION_UNAVAILABLE', '此任务绑定的插件版本已释放，请重新开始任务');
    if (this.sessionActive(sessionId)) this.bindings.set(key, { ...version, sessionId });
    const previous = this.backends.get(key);
    if (previous?.directoryKey === version.directoryKey) return previous;
    if (previous?.busy) fail('PLUGIN_BUSY', '此会话的插件调用仍在执行');
    if (!previous && this.backends.size >= 8) fail('PLUGIN_CAPACITY', '浏览器会话已满，请等待空闲会话释放');
    const directory = path.join(this.directory, id, 'versions', version.directoryKey);
    const session = path.join(this.directory, id, 'sessions', sessionId);
    const value = { id, sessionId, directoryKey: version.directoryKey, busy: 0, usedAt: Date.now(), queue: Promise.resolve(), close: async () => { await value.ready?.then(client => client.close()).catch(() => {}); } };
    this.backends.set(key, value);
    value.ready = (async () => {
      // One Chrome process may own a profile at a time, including during upgrades.
      if (previous) await previous.close();
      await fs.mkdir(session, { recursive: true, mode: 0o700 });
      if (this.backendFactory) return this.backendFactory(id, sessionId, directory);
      const env = { ...workerEnvironment(), ...this.getEnvironment() };
      if (id === 'web-access') await atomicJson(path.join(session, 'web-search.json'), {
        ...(env.HTTPS_PROXY ? { proxy: env.HTTPS_PROXY, ssrf: { trustEnvProxy: true } } : {}),
        searchRouting: { providers: ['duckduckgo', 'exa'], fallbackOn: ['unsupported', 'transient', 'quota', 'network', 'invalid-response'] } });
      const options = id === 'web-access' ? { command: process.execPath, args: [path.join(directory, 'node_modules/pi-web-access/dist/mcp-cli.js')], cwd: session, env: { ...env, PI_CODING_AGENT_DIR: session } } :
        { command: path.join(directory, '.venv/bin/python'), args: [path.join(directory, 'server.py')], cwd: session,
          env: { ...env, AGENTGO_BROWSER_DATA: session, AGENTGO_BROWSER_EXECUTABLE: path.join(directory, 'browser', version.entry.platforms[process.platform + '-' + process.arch].chrome.executable), AGENTGO_BROWSER_NO_SANDBOX: state.noSandbox ? '1' : '0' } };
      const client = new McpClient({ name: 'AgentGo curated plugins', version: '1', requestTimeoutMs: 90000 });
      await client.connect(new StdioTransport({ ...options, inheritEnv: false, maxMessageBytes: 2 * 1024 * 1024, maxStderrBytes: 4000 }));
      if (id === 'browser-use') {
        const close = client.close.bind(client); let closing;
        client.close = () => closing ??= (async () => {
          // Flush Chrome's persistent profile before the stdio transport signals its process group.
          try { await client.callTool('browser_close_all', {}, { timeoutMs: 20000 }); }
          finally { await close(); }
        })();
      }
      return client;
    })().catch(error => { if (this.backends.get(key) === value) this.backends.delete(key); throw error; });
    return value;
  }
  async tools(id, sessionId, directoryKey) {
    this.requestActive(id, sessionId, 1); let backend;
    try {
      backend = await this.backend(id, sessionId, directoryKey); backend.busy++; const client = await backend.ready;
      const tools = await client.listTools({ timeoutMs: 20000 }); backend.usedAt = Date.now();
      // These start a second model or arbitrary shell; AgentGo supplies its own model.
      return tools.filter(tool => !['retry_with_browser_use_agent', 'browser_extract_content', 'browser_run_python', 'browser_run_code'].includes(tool.name));
    } finally { if (backend) { backend.busy--; backend.usedAt = Date.now(); } this.requestActive(id, sessionId, -1); }
  }
  async call(id, sessionId, name, args, directoryKey) {
    this.requestActive(id, sessionId, 1);
    try {
      const backend = await this.backend(id, sessionId, directoryKey); backend.busy++; backend.usedAt = Date.now();
      const binding = this.bindings.get(id + ':' + sessionId); if (binding) binding.used = true;
      const operation = backend.queue.then(async () => {
        const client = await backend.ready;
        const tools = await this.tools(id, sessionId, backend.directoryKey);
        if (!tools.some(tool => tool.name === name)) fail('TOOL_NOT_FOUND', '插件不支持此工具');
        const result = await client.callTool(name, args, { timeoutMs: 90000 });
        if (JSON.stringify({ resultJson: JSON.stringify(result) }).length > 900000) fail('PLUGIN_RESULT_TOO_LARGE', '返回过大，请缩小查询或截图范围；不要重复修改');
        return result;
      });
      backend.queue = operation.catch(() => {});
      try { return await operation; } finally { backend.busy--; backend.usedAt = Date.now(); }
    } finally { this.requestActive(id, sessionId, -1); }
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
      const [id, sessionId] = parts.map(decodeURIComponent), directoryKey = new URL(request.url, this.baseUrl).searchParams.get('version') ?? undefined;
      this.state(id);
      if (message.id === undefined) { response.writeHead(202); response.end(); return; }
      let result;
      if (message.method === 'initialize') {
        const version = this.bindings.get(id + ':' + sessionId) ?? this.versions.get(id + ':' + (directoryKey ?? this.state(id).installedKey));
        result = { protocolVersion: '2025-03-26', capabilities: { tools: {} }, serverInfo: { name: id, version: version?.entry.upstreamVersion ?? '1' } };
      }
      else if (message.method === 'ping') result = {};
      else if (message.method === 'tools/list') result = { tools: await this.tools(id, sessionId, directoryKey) };
      else if (message.method === 'tools/call') result = await this.call(id, sessionId, message.params.name, message.params.arguments ?? {}, directoryKey);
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
    await this.tickOperation?.catch(() => {});
    await Promise.all(PLUGIN_IDS.map(id => this.closeBackends(id)));
    this.server?.closeAllConnections(); await new Promise(resolve => this.server ? this.server.close(resolve) : resolve());
  }
}
