import { fail, text } from './errors.mjs';
import { findAgentProvider } from './provider-catalog.mjs';

export function normalizeModel(value) {
  const provider = findAgentProvider(value?.provider);
  if (!provider) fail('INVALID_MODEL', '请选择受支持的国内模型服务');
  const modelId = text(value.modelId, '模型名称', 200).trim();
  const address = value.baseUrl || provider.baseUrl;
  let url;
  try { url = new URL(address); } catch { fail('INVALID_MODEL', '模型服务地址无效'); }
  if (url.username || url.password || url.search || url.hash) fail('INVALID_MODEL', '服务地址不能包含凭据、查询参数或片段');
  const loopback = ['localhost','127.0.0.1','[::1]'].includes(url.hostname);
  if (url.protocol !== 'https:' && !(url.protocol === 'http:' && loopback)) fail('INVALID_MODEL', '请使用 HTTPS；仅本机服务允许 HTTP');
  const baseUrl = url.href.replace(/\/+$/, '');
  const model = { provider: provider.id, modelId, baseUrl };
  // Omit absent levels to retain request identity for messages created before this field existed.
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
    : { Authorization: 'Bearer ' + key };
  let response;
  try {
    response = await fetchImpl(model.baseUrl + provider.modelsPath, {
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
  if (!Array.isArray(body?.data)) fail('UNSUPPORTED_VALIDATION', '模型服务没有返回标准模型列表');
  // Authenticated listing is useful even when an alias is absent from this page.
  return { valid: true, checkedAt: new Date().toISOString(), modelAvailable: body.data.some(item => item?.id === model.modelId) };
}
