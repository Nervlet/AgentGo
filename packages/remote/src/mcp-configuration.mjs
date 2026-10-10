import fs from 'node:fs';
import path from 'node:path';
import { createHash, randomUUID } from 'node:crypto';
import { fileURLToPath, pathToFileURL } from 'node:url';
import { fail, text } from './errors.mjs';

const sdkDirectory = path.dirname(fileURLToPath(import.meta.resolve('@earendil-works/pi-coding-agent')));
const { validateMcpServerConfig } = await import(pathToFileURL(path.join(sdkDirectory, 'core/mcp-servers.js')).href);
const LIMIT = 256 * 1024;
const record = value => !!value && typeof value === 'object' && !Array.isArray(value);
const revision = bytes => createHash('sha256').update(bytes).digest('hex');
function httpUrl(value) {
  try {
    const raw = text(value, 'MCP 地址', 2048).trim(), url = new URL(raw);
    if (!['http:', 'https:'].includes(url.protocol) || !url.hostname || url.username || url.password || url.search || url.hash || /[\u0000-\u0020\\]/.test(raw)) throw Error();
    return url.toString();
  } catch { fail('INVALID_MCP_URL', '请输入不含凭据、查询参数或片段的 MCP HTTP 地址'); }
}
function json(value, kind) {
  try {
    if (typeof value !== 'string' || value.length > 32000) throw Error();
    const parsed = JSON.parse(value);
    if (kind === 'args' ? !Array.isArray(parsed) || parsed.length > 100 || parsed.some(item => typeof item !== 'string' || item.length > 4096 || item.includes('\0')) :
      !record(parsed) || Object.keys(parsed).length > 100 || Object.entries(parsed).some(([key, item]) => !/^[A-Za-z_][A-Za-z0-9_]*$/.test(key) || typeof item !== 'string' || item.includes('\0'))) throw Error();
    return parsed;
  } catch { fail('INVALID_MCP_CONFIG', kind === 'args' ? '参数须为 JSON 字符串数组' : '环境变量须为 JSON 字符串对象'); }
}

/** Edits only this login user's machine config; it never loads a project config or starts a server. */
export class McpConfiguration {
  constructor(resourceHome) { this.directory = path.join(resourceHome, '.pi', 'agent'); this.file = path.join(this.directory, 'mcp.json'); }
  read() {
    for (const directory of [path.dirname(this.directory), this.directory]) {
      try { const stat = fs.lstatSync(directory); if (!stat.isDirectory() || stat.isSymbolicLink()) fail('MCP_CONFIG_PATH', 'MCP 配置目录须为普通目录'); }
      catch (error) { if (error.code !== 'ENOENT') throw error; }
    }
    let bytes = Buffer.alloc(0);
    try {
      const fd = fs.openSync(this.file, fs.constants.O_RDONLY | fs.constants.O_NOFOLLOW);
      try {
        const stat = fs.fstatSync(fd);
        if (!stat.isFile() || stat.size > LIMIT || stat.nlink !== 1) fail('INVALID_MCP_CONFIG', 'MCP 配置须为不超过 256 KiB 的独立普通文件');
        bytes = fs.readFileSync(fd); if (bytes.length > LIMIT) fail('INVALID_MCP_CONFIG', 'MCP 配置超过 256 KiB');
      } finally { fs.closeSync(fd); }
    } catch (error) { if (error.code !== 'ENOENT') { if (error.code === 'ELOOP') fail('MCP_CONFIG_PATH', '不能通过符号链接编辑 MCP 配置'); throw error; } }
    let config;
    try { config = bytes.length ? JSON.parse(bytes.toString('utf8')) : {}; }
    catch { fail('INVALID_MCP_CONFIG', '远程 mcp.json 格式有误，请先修复文件'); }
    if (!record(config) || (config.mcpServers !== undefined && !record(config.mcpServers))) fail('INVALID_MCP_CONFIG', '远程 mcp.json 需要 mcpServers 对象');
    if (Object.keys(config.mcpServers ?? {}).length > 64) fail('INVALID_MCP_CONFIG', 'MCP 服务数量超过 64 个');
    return { config, revision: revision(bytes) };
  }
  present(name, config, rev) {
    const transport = typeof config?.url === 'string' ? 'http' : 'stdio';
    let editable = typeof validateMcpServerConfig(name, config) !== 'string';
    let url = '';
    if (transport === 'http') { try { url = httpUrl(config.url); } catch { editable = false; } }
    return { id: name, name, transport, url, command: transport === 'stdio' && typeof config?.command === 'string' ? config.command : '',
      argumentsJson: transport === 'stdio' ? JSON.stringify(config?.args ?? []) : '[]', enabled: config?.enabled !== false,
      hasToken: record(config?.headers) && Object.keys(config.headers).some(key => key.toLowerCase() === 'authorization'),
      hasEnvironment: record(config?.env) && Object.keys(config.env).length > 0, revision: rev, editable };
  }
  list() {
    const state = this.read();
    return { mcpServers: Object.entries(state.config.mcpServers ?? {}).map(([name, config]) => this.present(name, config, state.revision)) };
  }
  /** Private SSH management request for the authenticated native settings viewer, not a model tool. */
  readSecrets(id, expectedRevision) {
    const state = this.read();
    if (state.revision !== expectedRevision || !Object.hasOwn(state.config.mcpServers ?? {}, id)) fail('MCP_REVISION_CONFLICT', 'MCP 配置已变更，请重新读取');
    const config = state.config.mcpServers[id];
    const auth = Object.entries(record(config.headers) ? config.headers : {}).find(([key]) => key.toLowerCase() === 'authorization')?.[1];
    const token = typeof auth === 'string' ? auth.replace(/^Bearer\s+/i, '') : '';
    const environmentJson = record(config.env) ? JSON.stringify(config.env, null, 2) : '';
    if (token.length > 16000 || environmentJson.length > 32000) fail('INVALID_MCP_CONFIG', '已保存配置过大，无法预览');
    // Return literals only. Do not execute commands, resolve environment references or expose OAuth caches.
    return { mcpSecrets: { token, environmentJson } };
  }
  commit(state) {
    const content = JSON.stringify(state.config, null, 2) + '\n';
    if (Buffer.byteLength(content) > LIMIT) fail('INVALID_MCP_CONFIG', 'MCP 配置超过 256 KiB');
    fs.mkdirSync(this.directory, { recursive: true, mode: 0o700 });
    const temporary = path.join(this.directory, '.mcp-' + randomUUID() + '.tmp');
    try {
      const fd = fs.openSync(temporary, 'wx', 0o600);
      try { fs.writeFileSync(fd, content); fs.fsyncSync(fd); } finally { fs.closeSync(fd); }
      if (this.read().revision !== state.revision) fail('MCP_REVISION_CONFLICT', 'MCP 配置已变更，请重新读取后修改');
      fs.renameSync(temporary, this.file);
    } finally { try { fs.unlinkSync(temporary); } catch (error) { if (error.code !== 'ENOENT') throw error; } }
    return revision(content);
  }
  save(draft) {
    if (!record(draft)) fail('INVALID_MCP_CONFIG', 'MCP 配置无效');
    const state = this.read(), servers = state.config.mcpServers ?? {};
    const existing = draft.id && Object.hasOwn(servers, draft.id) ? servers[draft.id] : undefined;
    if (draft.id && (!existing || draft.revision !== state.revision)) fail('MCP_REVISION_CONFLICT', 'MCP 配置已变更，请重新读取后修改');
    const name = text(draft.name, '名称', 60).trim();
    if (!/^[A-Za-z0-9_-]+$/.test(name) || ['__proto__', 'constructor', 'prototype'].includes(name)) fail('INVALID_MCP_NAME', '远程服务名称仅支持字母、数字、下划线和短横线');
    if (Object.keys(servers).some(key => key !== draft.id && key.replaceAll('-', '_') === name.replaceAll('-', '_'))) fail('MCP_NAME_CONFLICT', '已存在同名 MCP 服务');
    if (!existing && Object.keys(servers).length >= 64) fail('MCP_LIMIT', '最多配置 64 个 MCP 服务');
    if (typeof draft.enabled !== 'boolean' || !['http', 'stdio'].includes(draft.transport)) fail('INVALID_MCP_CONFIG', '请选择 MCP 连接方式');
    if (existing && !this.present(draft.id, existing, state.revision).editable) fail('INVALID_MCP_CONFIG', '请先在远程修复此服务的配置');
    const previousType = existing?.url !== undefined ? 'http' : 'stdio';
    if (existing && previousType !== draft.transport) fail('INVALID_MCP_CONFIG', '已有服务不能切换连接方式，请新建服务');
    const next = { ...existing, type: draft.transport, enabled: draft.enabled };
    if (draft.transport === 'http') {
      next.url = httpUrl(draft.url);
      if (draft.token !== undefined && (typeof draft.token !== 'string' || draft.token.length > 16000 || /[\r\n\0]/.test(draft.token))) fail('INVALID_MCP_TOKEN', '访问令牌格式无效');
      const headers = { ...existing?.headers }, authKeys = Object.keys(headers).filter(key => key.toLowerCase() === 'authorization');
      if (existing && next.url !== httpUrl(existing.url)) {
        if (existing.auth || existing.oauth || Object.keys(headers).some(key => !authKeys.includes(key))) fail('MCP_AUTH_BOUND', '此服务包含自定义认证，更换地址前请在远程清理相关认证配置');
        if (authKeys.length && !draft.token?.trim() && !draft.clearToken) fail('MCP_AUTH_BOUND', '更换地址时，请重新填写或清除访问令牌');
      }
      if (draft.clearToken || draft.token?.trim()) { for (const key of authKeys) delete headers[key]; }
      if (!draft.clearToken && draft.token?.trim()) headers.Authorization = 'Bearer ' + draft.token.trim();
      if (Object.keys(headers).length) next.headers = headers; else delete next.headers;
    } else {
      next.command = text(draft.command, '启动命令', 4096).trim();
      if (/[\r\n]/.test(next.command)) fail('INVALID_MCP_CONFIG', '启动命令只填写可执行文件，参数单独填写');
      next.args = json(draft.argumentsJson ?? '[]', 'args');
      const retargeted = existing && (next.command !== existing.command || JSON.stringify(next.args) !== JSON.stringify(existing.args ?? []));
      if (retargeted && Object.keys(existing.env ?? {}).length && !draft.environmentJson && !draft.clearEnvironment) fail('MCP_ENV_BOUND', '更换命令或参数时，请重新填写或清除环境变量');
      if (draft.clearEnvironment) delete next.env;
      else if (draft.environmentJson) next.env = json(draft.environmentJson, 'env');
    }
    if (typeof validateMcpServerConfig(name, next) === 'string') fail('INVALID_MCP_CONFIG', 'MCP 配置无效，请检查字段');
    if (draft.id) delete servers[draft.id];
    Object.defineProperty(servers, name, { value: next, enumerable: true, configurable: true, writable: true });
    state.config.mcpServers = servers;
    const rev = this.commit(state);
    return { mcpServer: this.present(name, next, rev) };
  }
  remove(id, expectedRevision) {
    const state = this.read();
    if (state.revision !== expectedRevision || !Object.hasOwn(state.config.mcpServers ?? {}, id)) fail('MCP_REVISION_CONFLICT', 'MCP 配置已变更，请重新读取后修改');
    delete state.config.mcpServers[id]; this.commit(state); return { removed: true };
  }
}
