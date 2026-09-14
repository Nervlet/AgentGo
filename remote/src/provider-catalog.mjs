// App-supported domestic providers. Model capabilities come from the pinned Pi registry.
// Keep platform and subscription credentials separate; never silently change regions or billing plans.
export const AGENT_PROVIDERS = [
  { id: 'deepseek', label: 'DeepSeek', baseUrl: 'https://api.deepseek.com', defaultModel: 'deepseek-v4-flash',
    keyHint: '使用 DeepSeek 开放平台 API Key。', modelsPath: '/models', validationApi: 'bearer' },
  { id: 'moonshotai-cn', label: 'Kimi 开放平台 · 国内', baseUrl: 'https://api.moonshot.cn/v1', defaultModel: 'kimi-k2.7-code',
    keyHint: '使用月之暗面国内开放平台 API Key；不能使用 Kimi Code 会员 Key。', modelsPath: '/models', validationApi: 'bearer' },
  { id: 'kimi-coding', label: 'Kimi Code', baseUrl: 'https://api.kimi.com/coding', defaultModel: 'kimi-for-coding',
    keyHint: '使用 Kimi Code 会员控制台的编程专用 Key；与开放平台 Key 不通用。', modelsPath: '/v1/models', validationApi: 'bearer' },
  { id: 'minimax-cn', label: 'MiniMax · 国内', baseUrl: 'https://api.minimaxi.com/anthropic', defaultModel: 'MiniMax-M2.7',
    keyHint: '使用 MiniMax 国内 API Key 或 Token Plan Key，按所填 Key 对应的资源计费。', modelsPath: '/v1/models', validationApi: 'anthropic' },
  { id: 'zai-coding-cn', label: '智谱 GLM Coding · 国内', baseUrl: 'https://open.bigmodel.cn/api/coding/paas/v4', defaultModel: 'glm-5.3',
    keyHint: '使用智谱国内 GLM Coding Plan 的 Key；请确认套餐包含所选模型。', modelsPath: '', validationApi: 'none' },
  { id: 'qwen-token-plan-cn', label: '阿里百炼 Token Plan · 国内', baseUrl: 'https://token-plan.cn-beijing.maas.aliyuncs.com/compatible-mode/v1', defaultModel: 'qwen3.7-plus',
    keyHint: '使用北京地域 Token Plan 专用 Key；不能使用普通 DashScope 按量或 Coding Plan Key。', modelsPath: '', validationApi: 'none' },
  { id: 'xiaomi', label: '小米 MiMo', baseUrl: 'https://api.xiaomimimo.com/v1', defaultModel: 'mimo-v2.5',
    keyHint: '使用小米 MiMo 开放平台按量 API Key；Token Plan 请选对应套餐入口。', modelsPath: '/models', validationApi: 'bearer' },
  { id: 'xiaomi-token-plan-cn', label: '小米 MiMo Token Plan · 国内', baseUrl: 'https://token-plan-cn.xiaomimimo.com/v1', defaultModel: 'mimo-v2.5',
    keyHint: '使用小米中国集群 Token Plan 专用 Key（tp- 开头）；与按量 Key 分开管理。', modelsPath: '', validationApi: 'none' },
  { id: 'ant-ling', label: '蚂蚁百灵', baseUrl: 'https://api.ant-ling.com/v1', defaultModel: 'Ling-2.6-1T',
    keyHint: '使用蚂蚁百灵开放平台 API Token。', modelsPath: '', validationApi: 'none' }
];

export function findAgentProvider(id) {
  return AGENT_PROVIDERS.find(provider => provider.id === id);
}

let catalogRuntime;
export async function piProviderModels(id) {
  if (!catalogRuntime) catalogRuntime = Promise.all([
    import('@earendil-works/pi-coding-agent'), import('@earendil-works/pi-ai')
  ]).then(([sdk, ai]) => sdk.ModelRuntime.create({
    credentials: new ai.InMemoryCredentialStore(), modelsStore: new ai.InMemoryModelsStore(),
    modelsPath: null, allowModelNetwork: false, refreshOnCreate: false
  }));
  return (await catalogRuntime).getModels(id);
}

export async function piModelThinkingLevels(model) {
  const { getSupportedThinkingLevels } = await import('@earendil-works/pi-ai');
  return getSupportedThinkingLevels(model);
}
