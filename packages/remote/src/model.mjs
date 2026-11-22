import {createHash} from 'node:crypto';
import { fail, text } from './errors.mjs';
import { findAgentProvider } from './provider-catalog.mjs';
import { supportsFastMode } from './fast-mode.mjs';
export const oauthAccountSubject=accountId=>createHash('sha256').update(accountId).digest('hex');
export const CODEX_BASE_URL = 'https://chatgpt.com/backend-api';

export function normalizeServiceUrl(address) {
  if (typeof address !== 'string' || !address || address.length > 2048 || /[\\\u0000-\u0020\u007f]/.test(address)) fail('INVALID_MODEL','模型服务地址无效');
  let url;
  try { url = new URL(address); } catch { fail('INVALID_MODEL', '模型服务地址无效'); }
  if (url.username || url.password || url.search || url.hash) fail('INVALID_MODEL', '服务地址不能包含凭据、查询参数或片段');
  const loopback = ['localhost','127.0.0.1','[::1]'].includes(url.hostname);
  if (url.protocol !== 'https:' && !(url.protocol === 'http:' && loopback)) fail('INVALID_MODEL', '请使用 HTTPS；仅本机服务允许 HTTP');
  return url.href.replace(/\/+$/, '');
}
export function normalizeProviderConfig(provider, value) {
  if (value !== undefined && (!value || typeof value !== 'object' || Array.isArray(value))) fail('INVALID_MODEL','模型服务配置无效');
  const fields=provider.configFields ?? [], result={};
  for (const key of Object.keys(value ?? {})) if (!fields.some(field=>field.key===key)) fail('INVALID_MODEL','此供应商不支持所填配置字段');
  for (const field of fields) {
    const original=value?.[field.key];
    if (original !== undefined && typeof original !== 'string') fail('INVALID_MODEL',field.label+'无效');
    const item=(original ?? '').trim() || field.defaultValue || '';
    if (!item && field.required) fail('INVALID_MODEL','请填写'+field.label);
    if (!item) continue;
    const valid=field.key==='cloudflareAccountId' ? /^[a-fA-F0-9]{32}$/.test(item) :
      field.key==='region' ? /^[a-z]{2}(?:-[a-z0-9]+)+-\d+$/.test(item) :
      /^[a-zA-Z0-9._-]{1,200}$/.test(item);
    if (!valid) fail('INVALID_MODEL',field.label+'格式无效');
    result[field.key]=item;
  }
  return Object.keys(result).length ? result : undefined;
}
export function providerRequestEnv(model) {
  const config=model.config ?? {}, env={};
  if (model.provider==='amazon-bedrock') {env.AWS_REGION=config.region;env.AWS_BEDROCK_FORCE_HTTP1='1';}
  if (model.provider==='cloudflare-workers-ai' || model.provider==='cloudflare-ai-gateway') {
    env.CLOUDFLARE_ACCOUNT_ID=config.cloudflareAccountId;
    if (model.provider==='cloudflare-ai-gateway') env.CLOUDFLARE_GATEWAY_ID=config.cloudflareGatewayId;
  }
  if (model.provider==='azure') {
    env.AZURE_OPENAI_BASE_URL=model.baseUrl;
    if (config.azureApiVersion) env.AZURE_OPENAI_API_VERSION=config.azureApiVersion;
    if (config.azureDeployment) env.AZURE_OPENAI_DEPLOYMENT_NAME_MAP=model.modelId+'='+config.azureDeployment;
  }
  return env;
}
export function normalizeModel(value) {
  const provider = findAgentProvider(value?.provider);
  if (!provider) fail('INVALID_MODEL', '请选择受支持的模型服务');
  const modelId = text(value.modelId, '模型名称', 200).trim();
  if (value.baseUrl !== undefined && typeof value.baseUrl !== 'string') fail('INVALID_MODEL','模型服务地址无效');
  const address = (value.baseUrl ?? provider.baseUrl).trim();
  if (!address && provider.baseUrlRequired) fail('INVALID_MODEL','请填写'+provider.label+'资源端点');
  const baseUrl = address ? normalizeServiceUrl(address) : '';
  if (provider.id === 'openai-codex' && baseUrl !== CODEX_BASE_URL) fail('INVALID_MODEL', 'Codex 登录授权仅支持官方服务地址');
  const model = { provider: provider.id, modelId, baseUrl };
  if(value.accountSubject!==undefined){
    if(provider.id!=='openai-codex'||typeof value.accountSubject!=='string'||!/^[a-f0-9]{64}$/.test(value.accountSubject))
      fail('INVALID_MODEL','Invalid model account identity.');
    model.accountSubject=value.accountSubject;
  }
  if (value.fastMode !== undefined) {
    if (typeof value.fastMode !== 'boolean') fail('INVALID_MODEL', 'Fast mode must be a boolean.');
    if (value.fastMode && !supportsFastMode(model)) fail('INVALID_MODEL', 'Fast mode is unavailable for this model.');
    model.fastMode = value.fastMode;
  }
  const config=normalizeProviderConfig(provider,value.config);
  if (config) model.config=config;
  // An absent level leaves reasoning selection to the provider/SDK.
  if (value.thinkingLevel !== undefined) {
    if (!['off','minimal','low','medium','high','xhigh','max'].includes(value.thinkingLevel))
      fail('INVALID_MODEL', '推理强度无效');
    model.thinkingLevel = value.thinkingLevel;
  }
  return model;
}
export function modelChoiceKey(model) {
  return JSON.stringify([model.provider,model.modelId,model.baseUrl??'',model.config??null,
    model.thinkingLevel??'',model.fastMode===true,model.accountSubject??'']);
}
export function apiKeyFrom(value) {
  const key = text(value?.apiKey, 'API Key', 16384).trim();
  if (!key) fail('INVALID_CREDENTIAL','请填写 API Key');
  if (/[\r\n]/.test(key)) fail('INVALID_CREDENTIAL', 'API Key 不能包含换行');
  return key;
}
// Validate the broker's access token locally, never refresh it or claim to verify its signature.
// OpenAI remains the token authority; these checks bind routing/account metadata and expiry.
export function normalizeCredential(model, value, now = Date.now()) {
  if (!value || typeof value !== 'object' || Array.isArray(value) ||
    Object.keys(value).some(key => !['apiKey','authType','accountId','expiresAt'].includes(key)))
    fail('INVALID_CREDENTIAL', '凭据格式无效，请重新连接模型服务');
  if (model.provider !== 'openai-codex') {
    if ((value.authType !== undefined && value.authType !== 'apiKey') || value.accountId !== undefined || value.expiresAt !== undefined)
      fail('INVALID_CREDENTIAL', '此服务需要 API Key 凭据');
    return {apiKey:apiKeyFrom(value)};
  }
  if (model.baseUrl !== CODEX_BASE_URL || value.authType !== 'oauth' || typeof value.apiKey !== 'string' ||
    value.apiKey.length > 16384 || !/^[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+$/.test(value.apiKey))
    fail('INVALID_CREDENTIAL', 'Codex 需要有效的登录授权，请重新登录');
  if (typeof value.accountId !== 'string' || !/^[a-zA-Z0-9_-]{1,200}$/.test(value.accountId) ||
    !Number.isSafeInteger(value.expiresAt) || value.expiresAt <= 0)
    fail('INVALID_CREDENTIAL', 'Codex 登录信息不完整，请重新登录');
  let header, payload;
  try {
    const parts=value.apiKey.split('.');
    header=JSON.parse(Buffer.from(parts[0],'base64url').toString('utf8'));
    payload=JSON.parse(Buffer.from(parts[1],'base64url').toString('utf8'));
  } catch { fail('INVALID_CREDENTIAL', 'Codex 登录授权格式无效，请重新登录'); }
  if (!header || typeof header.alg !== 'string' || header.alg.toLowerCase() === 'none' ||
    payload?.['https://api.openai.com/auth']?.chatgpt_account_id !== value.accountId ||
    !Number.isSafeInteger(payload.exp) || payload.exp <= 0 || !Number.isSafeInteger(payload.exp * 1000))
    fail('INVALID_CREDENTIAL', 'Codex 登录账号或有效期不匹配，请重新登录');
  if(model.accountSubject&&model.accountSubject!==oauthAccountSubject(value.accountId))fail('ACCOUNT_MISMATCH','This chat uses a different signed-in account. Select its account on this device.');
  const expiresAt=Math.min(value.expiresAt,payload.exp * 1000);
  if (expiresAt <= now) fail('CREDENTIAL_EXPIRED', 'Codex 登录已过期，请在手机刷新授权后重试');
  if (payload.nbf !== undefined && (!Number.isFinite(payload.nbf) || payload.nbf * 1000 > now + 30000))
    fail('INVALID_CREDENTIAL', 'Codex 登录授权尚未生效，请稍后重试');
  return {apiKey:value.apiKey,authType:'oauth',accountId:value.accountId,expiresAt};
}
export async function checkCredentials(params, fetchImpl = fetch) {
  const model = normalizeModel(params.model);
  const provider = findAgentProvider(model.provider);
  const key = normalizeCredential(model, params.credential).apiKey;
  // Never issue a billable generation merely to validate a key. Some coding-plan
  // endpoints expose messages only; keeping them unverified is the honest result.
  if (provider.validationApi === 'none' || !provider.modelsPath) {
    fail('UNSUPPORTED_VALIDATION', provider.label + ' 暂不支持无生成请求的凭据验证，可保存后在对话中使用');
  }
  const headers = provider.validationApi === 'anthropic'
    ? { 'x-api-key': key, 'anthropic-version': '2023-06-01' }
    : provider.validationApi === 'google' ? { 'x-goog-api-key': key } : { Authorization: 'Bearer ' + key };
  let response;
  try {
    response = await fetchImpl((model.baseUrl || provider.baseUrl) + provider.modelsPath, {
      method: 'GET', headers, signal: AbortSignal.timeout(12000), redirect: 'error'
    });
  } catch { fail('NETWORK_ERROR', '无法访问模型服务，请检查地址和远端网络'); }
  if (response.status === 401 || response.status === 403) { await response.body?.cancel(); fail('AUTH_FAILED', '模型服务拒绝了此凭据，请检查 Key 与账号权限'); }
  if (response.status === 404 || response.status === 405 || response.status === 501) { await response.body?.cancel(); fail('UNSUPPORTED_VALIDATION', '此服务没有可用的模型列表接口，尚未验证凭据'); }
  if (!response.ok) { await response.body?.cancel(); fail('NETWORK_ERROR', '模型服务暂时无法验证凭据（HTTP ' + response.status + '）'); }
  let body;
  try {
    const reader = response.body.getReader(); let size = 0; const chunks = [];
    while (true) { const part = await reader.read(); if (part.done) break; size += part.value.length; if (size > 1024 * 1024) { await reader.cancel(); fail('UNSUPPORTED_VALIDATION', '模型列表响应过大'); } chunks.push(part.value); }
    body = JSON.parse(Buffer.concat(chunks).toString('utf8'));
  } catch { fail('UNSUPPORTED_VALIDATION', '模型服务返回了无法识别的模型列表'); }
  const entries = provider.validationApi === 'google' ? body?.models : body?.data;
  if (!Array.isArray(entries)) fail('UNSUPPORTED_VALIDATION', '模型服务没有返回标准模型列表');
  // Authenticated listing is useful even when an alias is absent from this page.
  return { valid: true, checkedAt: new Date().toISOString(), modelAvailable: entries.some(item => (item?.id ?? item?.slug ?? item?.name?.replace(/^models\//, '')) === model.modelId) };
}
