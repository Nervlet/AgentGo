import { fail, text } from './errors.mjs';
import { findAgentProvider } from './provider-catalog.mjs';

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
  if (model.provider==='azure-openai-responses') {
    env.AZURE_OPENAI_BASE_URL=model.baseUrl;
    if (config.azureApiVersion) env.AZURE_OPENAI_API_VERSION=config.azureApiVersion;
    if (config.azureDeployment) env.AZURE_OPENAI_DEPLOYMENT_NAME_MAP=model.modelId+'='+config.azureDeployment;
  }
  return env;
}
export function normalizeModel(value) {
  const provider = findAgentProvider(value?.provider);
  if (!provider) fail('INVALID_MODEL', '请选择受支持的 API Key 模型服务');
  const modelId = text(value.modelId, '模型名称', 200).trim();
  if (value.baseUrl !== undefined && typeof value.baseUrl !== 'string') fail('INVALID_MODEL','模型服务地址无效');
  const address = (value.baseUrl ?? provider.baseUrl).trim();
  if (!address && provider.baseUrlRequired) fail('INVALID_MODEL','请填写'+provider.label+'资源端点');
  const baseUrl = address ? normalizeServiceUrl(address) : '';
  const model = { provider: provider.id, modelId, baseUrl };
  const config=normalizeProviderConfig(provider,value.config);
  if (config) model.config=config;
  // Omit absent levels to retain request identity for historical messages.
  if (value.thinkingLevel !== undefined) {
    if (!['off','minimal','low','medium','high','xhigh','max'].includes(value.thinkingLevel))
      fail('INVALID_MODEL', '推理强度无效');
    model.thinkingLevel = value.thinkingLevel;
  }
  return model;
}
export function apiKeyFrom(value) {
  const key = text(value?.apiKey, 'API Key', 16384).trim();
  if (!key) fail('INVALID_CREDENTIAL','请填写 API Key');
  if (/[\r\n]/.test(key)) fail('INVALID_CREDENTIAL', 'API Key 不能包含换行');
  return key;
}
export async function checkCredentials(params, fetchImpl = fetch) {
  const model = normalizeModel(params.model);
  const provider = findAgentProvider(model.provider);
  const key = apiKeyFrom(params.credential);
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
  return { valid: true, checkedAt: new Date().toISOString(), modelAvailable: entries.some(item => (item?.id ?? item?.name?.replace(/^models\//, '')) === model.modelId) };
}
