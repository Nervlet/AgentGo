// Explicit provider/model support; custom aliases and other providers stay unchanged.
const models = new Set(['gpt-6.1-sol', 'gpt-6-astra', 'gpt-6-sol', 'gpt-6-luna',
  'gpt-5.4', 'gpt-5.5', 'gpt-5.6-sol', 'gpt-5.6-terra', 'gpt-5.6-luna']);

export function supportsFastMode(model) {
  return models.has(model?.id ?? model?.modelId) &&
    (model.provider === 'openai-codex' || model.provider === 'openai' && (!model.api || model.api === 'openai-responses'));
}

export function fastModeOptions(model, enabled, options = {}) {
  if (enabled !== true || !supportsFastMode(model)) return options;
  // streamSimple drops provider-specific options. Its payload hook is supported
  // by both runtimes. Priority is accepted by API keys and ChatGPT OAuth alike.
  return { ...options, onPayload: async (payload, requestModel) => {
    const updated = await options.onPayload?.(payload, requestModel) ?? payload;
    return { ...updated, service_tier: 'priority' };
  } };
}
