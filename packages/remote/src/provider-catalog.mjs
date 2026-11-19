// Providers from pinned Pi 1.5.2. Codex accepts brokered OAuth access tokens only.
// Blank endpoints retain each model’s native API route; provider credentials stay separate.
export const AGENT_PROVIDERS = [
{
  "id": "meta",
  "label": "Meta",
  "baseUrl": "https://api.meta.ai/v1",
  "defaultModel": "muse-spark-1.3",
  "keyHint": "使用 Meta Model API Key。",
  "modelsPath": "",
  "validationApi": "none",
  "baseUrlRequired": false,
  "baseUrlHint": "可填写代理或兼容服务的完整 HTTPS 地址。",
  "configFields": []
},
  {
    "id": "openai-codex",
    "label": "OpenAI Codex",
    "authType": "oauth",
    "baseUrl": "https://chatgpt.com/backend-api",
    "defaultModel": "gpt-5.6-sol",
    "keyHint": "使用 ChatGPT 账号登录授权；短期访问令牌由本机管理，不支持填写 API Key。",
    "modelsPath": "",
    "validationApi": "none",
    "baseUrlRequired": false,
    "baseUrlHint": "使用 OpenAI Codex 官方服务，不支持自定义地址。",
    "configFields": []
  },
  {
    "id": "deepseek",
    "label": "DeepSeek",
    "baseUrl": "https://api.deepseek.com",
    "defaultModel": "deepseek-flash",
    "keyHint": "使用 DeepSeek 开放平台 API Key。",
    "modelsPath": "/models",
    "validationApi": "bearer",
    "baseUrlRequired": false,
    "baseUrlHint": "可填写代理或兼容服务的完整 HTTPS 地址。",
    "configFields": []
  },
  {
    "id": "moonshotai-cn",
    "label": "Kimi 开放平台 · 国内",
    "baseUrl": "https://api.moonshot.cn/v1",
    "defaultModel": "kimi-k2.7-code",
    "keyHint": "使用月之暗面国内开放平台 API Key；不能使用 Kimi Code 会员 Key。",
    "modelsPath": "/models",
    "validationApi": "bearer",
    "baseUrlRequired": false,
    "baseUrlHint": "可填写代理或兼容服务的完整 HTTPS 地址。",
    "configFields": []
  },
  {
    "id": "kimi-coding",
    "label": "Kimi Code",
    "baseUrl": "https://api.kimi.com/coding/v1",
    "defaultModel": "kimi-for-coding",
    "keyHint": "使用 Kimi Code 会员控制台的编程专用 Key；与开放平台 Key 不通用。",
    "modelsPath": "/models",
    "validationApi": "bearer",
    "baseUrlRequired": false,
    "baseUrlHint": "可填写代理或兼容服务的完整 HTTPS 地址。",
    "configFields": []
  },
  {
    "id": "minimax-cn",
    "label": "MiniMax · 国内",
    "baseUrl": "https://api.minimaxi.com/anthropic",
    "defaultModel": "MiniMax-M2.7",
    "keyHint": "使用 MiniMax 国内 API Key 或 Token Plan Key，按所填 Key 对应的资源计费。",
    "modelsPath": "/v1/models",
    "validationApi": "anthropic",
    "baseUrlRequired": false,
    "baseUrlHint": "可填写代理或兼容服务的完整 HTTPS 地址。",
    "configFields": []
  },
  {
    "id": "zai-coding-cn",
    "label": "智谱 GLM Coding · 国内",
    "baseUrl": "https://open.bigmodel.cn/api/coding/paas/v4",
    "defaultModel": "glm-5.3",
    "keyHint": "使用智谱国内 GLM Coding Plan 的 Key；请确认套餐包含所选模型。",
    "modelsPath": "",
    "validationApi": "none",
    "baseUrlRequired": false,
    "baseUrlHint": "可填写代理或兼容服务的完整 HTTPS 地址。",
    "configFields": []
  },
  {
    "id": "qwen-token-plan-cn",
    "label": "阿里百炼 Token Plan · 国内",
    "baseUrl": "https://token-plan.cn-beijing.maas.aliyuncs.com/compatible-mode/v1",
    "defaultModel": "qwen3.7-plus",
    "keyHint": "使用北京地域 Token Plan 专用 Key；不能使用普通 DashScope 按量或 Coding Plan Key。",
    "modelsPath": "",
    "validationApi": "none",
    "baseUrlRequired": false,
    "baseUrlHint": "可填写代理或兼容服务的完整 HTTPS 地址。",
    "configFields": []
  },
  {
    "id": "qwen-token-plan-individual-cn",
    "label": "阿里百炼 Token Plan 个人版 · 国内",
    "baseUrl": "https://token-plan.cn-beijing.maas.aliyuncs.com/compatible-mode/v1",
    "defaultModel": "qwen3.8-max",
    "keyHint": "使用北京地域 Token Plan 个人版专用 API Key；请确认套餐包含所选模型。",
    "modelsPath": "",
    "validationApi": "none",
    "baseUrlRequired": false,
    "baseUrlHint": "可填写代理或兼容服务的完整 HTTPS 地址。",
    "configFields": []
  },
  {
    "id": "xiaomi",
    "label": "小米 MiMo",
    "baseUrl": "https://api.xiaomimimo.com/v1",
    "defaultModel": "mimo-v2.6-pro",
    "keyHint": "使用小米 MiMo 开放平台按量 API Key；Token Plan 请选对应套餐入口。",
    "modelsPath": "/models",
    "validationApi": "bearer",
    "baseUrlRequired": false,
    "baseUrlHint": "可填写代理或兼容服务的完整 HTTPS 地址。",
    "configFields": []
  },
  {
    "id": "xiaomi-token-plan-cn",
    "label": "小米 MiMo Token Plan · 国内",
    "baseUrl": "https://token-plan-cn.xiaomimimo.com/v1",
    "defaultModel": "mimo-v2.6-pro",
    "keyHint": "使用小米中国集群 Token Plan 专用 Key（tp- 开头）；与按量 Key 分开管理。",
    "modelsPath": "",
    "validationApi": "none",
    "baseUrlRequired": false,
    "baseUrlHint": "可填写代理或兼容服务的完整 HTTPS 地址。",
    "configFields": []
  },
  {
    "id": "ant-ling",
    "label": "蚂蚁百灵",
    "baseUrl": "https://api.ant-ling.com/v1",
    "defaultModel": "Ling-2.6-1T",
    "keyHint": "使用蚂蚁百灵开放平台 API Token。",
    "modelsPath": "",
    "validationApi": "none",
    "baseUrlRequired": false,
    "baseUrlHint": "可填写代理或兼容服务的完整 HTTPS 地址。",
    "configFields": []
  },
  {
    "id": "amazon-bedrock",
    "label": "Amazon Bedrock",
    "baseUrl": "",
    "defaultModel": "amazon.nova-2-lite-v1:0",
    "keyHint": "填写 Amazon Bedrock API Key（Bearer Token）；此入口不读取 IAM Access Key、AWS Profile 或角色凭据。",
    "modelsPath": "",
    "validationApi": "none",
    "baseUrlRequired": false,
    "baseUrlHint": "留空使用各模型的 Pi 原生端点；仅在需要代理时填写完整 HTTPS 地址。",
    "configFields": [
      {
        "key": "region",
        "label": "AWS Region",
        "placeholder": "us-east-1",
        "required": true,
        "defaultValue": "us-east-1"
      }
    ]
  },
  {
    "id": "anthropic",
    "label": "Anthropic",
    "baseUrl": "https://api.anthropic.com",
    "defaultModel": "claude-sonnet-4-6",
    "keyHint": "使用 Anthropic 的 API Key；按对应账号权限及额度计费。",
    "modelsPath": "/v1/models",
    "validationApi": "anthropic",
    "baseUrlRequired": false,
    "baseUrlHint": "可填写代理或兼容服务的完整 HTTPS 地址。",
    "configFields": []
  },
  {
    "id": "azure",
    "label": "Azure OpenAI",
    "baseUrl": "",
    "defaultModel": "gpt-6.1-sol",
    "keyHint": "使用 Azure OpenAI 的 API Key；按对应账号权限及额度计费。",
    "modelsPath": "",
    "validationApi": "none",
    "baseUrlRequired": true,
    "baseUrlHint": "填写 Azure 资源端点，例如 https://your-resource.openai.azure.com；支持自定义部署名称。",
    "configFields": [
      {
        "key": "azureDeployment",
        "label": "部署名称",
        "placeholder": "留空使用当前模型 ID",
        "required": false,
        "defaultValue": ""
      },
      {
        "key": "azureApiVersion",
        "label": "API 版本",
        "placeholder": "v1",
        "required": false,
        "defaultValue": "v1"
      }
    ]
  },
  {
    "id": "baseten",
    "label": "Baseten",
    "baseUrl": "https://inference.baseten.co/v1",
    "defaultModel": "deepseek-ai/DeepSeek-V4-Flash-0731",
    "keyHint": "使用 Baseten 的 API Key；按对应账号权限及额度计费。",
    "modelsPath": "",
    "validationApi": "none",
    "baseUrlRequired": false,
    "baseUrlHint": "可填写代理或兼容服务的完整 HTTPS 地址。",
    "configFields": []
  },
  {
    "id": "cerebras",
    "label": "Cerebras",
    "baseUrl": "https://api.cerebras.ai/v1",
    "defaultModel": "qwen-3.8-27b",
    "keyHint": "使用 Cerebras 的 API Key；按对应账号权限及额度计费。",
    "modelsPath": "",
    "validationApi": "none",
    "baseUrlRequired": false,
    "baseUrlHint": "可填写代理或兼容服务的完整 HTTPS 地址。",
    "configFields": []
  },
  {
    "id": "cloudflare-ai-gateway",
    "label": "Cloudflare AI Gateway",
    "baseUrl": "",
    "defaultModel": "gpt-6.1-sol",
    "keyHint": "使用启用 AI Gateway 权限的 Cloudflare API Token；上游模型凭据在网关中配置，应用发送 cf-aig-authorization。",
    "modelsPath": "",
    "validationApi": "none",
    "baseUrlRequired": false,
    "baseUrlHint": "留空使用各模型的 Pi 原生端点；仅在需要代理时填写完整 HTTPS 地址。",
    "configFields": [
      {
        "key": "cloudflareAccountId",
        "label": "Cloudflare Account ID",
        "placeholder": "32 位账号标识",
        "required": true,
        "defaultValue": ""
      },
      {
        "key": "cloudflareGatewayId",
        "label": "AI Gateway ID",
        "placeholder": "网关名称",
        "required": true,
        "defaultValue": ""
      }
    ]
  },
  {
    "id": "cloudflare-workers-ai",
    "label": "Cloudflare Workers AI",
    "baseUrl": "",
    "defaultModel": "@cf/deepseek-ai/deepseek-v4-flash-0731",
    "keyHint": "使用具有 Workers AI 权限的 Cloudflare API Token，并填写 Account ID。",
    "modelsPath": "",
    "validationApi": "none",
    "baseUrlRequired": false,
    "baseUrlHint": "留空使用各模型的 Pi 原生端点；仅在需要代理时填写完整 HTTPS 地址。",
    "configFields": [
      {
        "key": "cloudflareAccountId",
        "label": "Cloudflare Account ID",
        "placeholder": "32 位账号标识",
        "required": true,
        "defaultValue": ""
      }
    ]
  },
  {
    "id": "fireworks",
    "label": "Fireworks",
    "baseUrl": "",
    "defaultModel": "accounts/fireworks/models/deepseek-v4p1-flash",
    "keyHint": "使用 Fireworks 的 API Key；按对应账号权限及额度计费。",
    "modelsPath": "",
    "validationApi": "none",
    "baseUrlRequired": false,
    "baseUrlHint": "留空使用各模型的 Pi 原生端点；仅在需要代理时填写完整 HTTPS 地址。",
    "configFields": []
  },
  {
    "id": "github-copilot",
    "label": "GitHub Copilot",
    "baseUrl": "https://api.individual.githubcopilot.com",
    "defaultModel": "gpt-6.1-sol",
    "keyHint": "填写可直接调用 Copilot API 的访问令牌；普通 GitHub PAT 不能替代 Copilot 会话令牌，此处不提供 OAuth 登录。",
    "modelsPath": "",
    "validationApi": "none",
    "baseUrlRequired": false,
    "baseUrlHint": "可填写代理或兼容服务的完整 HTTPS 地址。",
    "configFields": []
  },
  {
    "id": "google",
    "label": "Google",
    "baseUrl": "https://generativelanguage.googleapis.com/v1beta",
    "defaultModel": "gemini-2.5-flash",
    "keyHint": "使用 Google 的 API Key；按对应账号权限及额度计费。",
    "modelsPath": "/models",
    "validationApi": "google",
    "baseUrlRequired": false,
    "baseUrlHint": "可填写代理或兼容服务的完整 HTTPS 地址。",
    "configFields": []
  },
  {
    "id": "google-vertex",
    "label": "Google Vertex AI",
    "baseUrl": "",
    "defaultModel": "gemini-2.5-flash",
    "keyHint": "填写 Google Cloud Vertex AI Express 模式 API Key；此入口不需要 ADC、服务账号文件或项目/地域配置。",
    "modelsPath": "",
    "validationApi": "none",
    "baseUrlRequired": false,
    "baseUrlHint": "留空使用各模型的 Pi 原生端点；仅在需要代理时填写完整 HTTPS 地址。",
    "configFields": []
  },
  {
    "id": "groq",
    "label": "Groq",
    "baseUrl": "https://api.groq.com/openai/v1",
    "defaultModel": "llama-3.1-8b-instant",
    "keyHint": "使用 Groq 的 API Key；按对应账号权限及额度计费。",
    "modelsPath": "/models",
    "validationApi": "bearer",
    "baseUrlRequired": false,
    "baseUrlHint": "可填写代理或兼容服务的完整 HTTPS 地址。",
    "configFields": []
  },
  {
    "id": "huggingface",
    "label": "Hugging Face",
    "baseUrl": "https://router.huggingface.co/v1",
    "defaultModel": "MiniMaxAI/MiniMax-M2",
    "keyHint": "使用 Hugging Face 的 API Key；按对应账号权限及额度计费。",
    "modelsPath": "",
    "validationApi": "none",
    "baseUrlRequired": false,
    "baseUrlHint": "可填写代理或兼容服务的完整 HTTPS 地址。",
    "configFields": []
  },
  {
    "id": "minimax",
    "label": "MiniMax",
    "baseUrl": "https://api.minimax.io/anthropic",
    "defaultModel": "MiniMax-M2.7",
    "keyHint": "使用 MiniMax 的 API Key；按对应账号权限及额度计费。",
    "modelsPath": "",
    "validationApi": "none",
    "baseUrlRequired": false,
    "baseUrlHint": "可填写代理或兼容服务的完整 HTTPS 地址。",
    "configFields": []
  },
  {
    "id": "mistral",
    "label": "Mistral",
    "baseUrl": "https://api.mistral.ai",
    "defaultModel": "codestral-latest",
    "keyHint": "使用 Mistral 的 API Key；按对应账号权限及额度计费。",
    "modelsPath": "/v1/models",
    "validationApi": "bearer",
    "baseUrlRequired": false,
    "baseUrlHint": "可填写代理或兼容服务的完整 HTTPS 地址。",
    "configFields": []
  },
  {
    "id": "moonshotai",
    "label": "Moonshot AI",
    "baseUrl": "https://api.moonshot.ai/v1",
    "defaultModel": "kimi-k2.7-code",
    "keyHint": "使用 Moonshot AI 的 API Key；按对应账号权限及额度计费。",
    "modelsPath": "",
    "validationApi": "none",
    "baseUrlRequired": false,
    "baseUrlHint": "可填写代理或兼容服务的完整 HTTPS 地址。",
    "configFields": []
  },
  {
    "id": "nvidia",
    "label": "NVIDIA",
    "baseUrl": "https://integrate.api.nvidia.com/v1",
    "defaultModel": "nvidia/nemotron-3-ultra-550b-a55b",
    "keyHint": "使用 NVIDIA 的 API Key；按对应账号权限及额度计费。",
    "modelsPath": "",
    "validationApi": "none",
    "baseUrlRequired": false,
    "baseUrlHint": "可填写代理或兼容服务的完整 HTTPS 地址。",
    "configFields": []
  },
  {
    "id": "openai",
    "label": "OpenAI",
    "baseUrl": "https://api.openai.com/v1",
    "defaultModel": "gpt-6.1-sol",
    "keyHint": "使用 OpenAI 的 API Key；按对应账号权限及额度计费。",
    "modelsPath": "/models",
    "validationApi": "bearer",
    "baseUrlRequired": false,
    "baseUrlHint": "可填写代理或兼容服务的完整 HTTPS 地址。",
    "configFields": []
  },
  {
    "id": "opencode-go",
    "label": "OpenCode Go",
    "baseUrl": "",
    "defaultModel": "qwen3.7-plus",
    "keyHint": "使用 OpenCode Go 的 API Key；按对应账号权限及额度计费。",
    "modelsPath": "",
    "validationApi": "none",
    "baseUrlRequired": false,
    "baseUrlHint": "留空使用各模型的 Pi 原生端点；仅在需要代理时填写完整 HTTPS 地址。",
    "configFields": []
  },
  {
    "id": "opencode",
    "label": "OpenCode Zen",
    "baseUrl": "",
    "defaultModel": "claude-sonnet-4-6",
    "keyHint": "使用 OpenCode Zen 的 API Key；按对应账号权限及额度计费。",
    "modelsPath": "",
    "validationApi": "none",
    "baseUrlRequired": false,
    "baseUrlHint": "留空使用各模型的 Pi 原生端点；仅在需要代理时填写完整 HTTPS 地址。",
    "configFields": []
  },
  {
    "id": "openrouter",
    "label": "OpenRouter",
    "baseUrl": "",
    "defaultModel": "anthropic/claude-haiku-4.5",
    "keyHint": "使用 OpenRouter 的 API Key；按对应账号权限及额度计费。",
    "modelsPath": "",
    "validationApi": "none",
    "baseUrlRequired": false,
    "baseUrlHint": "留空使用各模型的 Pi 原生端点；仅在需要代理时填写完整 HTTPS 地址。",
    "configFields": []
  },
  {
    "id": "qwen-token-plan",
    "label": "Qwen Token Plan",
    "baseUrl": "https://token-plan.ap-southeast-1.maas.aliyuncs.com/compatible-mode/v1",
    "defaultModel": "qwen3.7-plus",
    "keyHint": "使用 Qwen Token Plan 的 API Key；按对应账号权限及额度计费。",
    "modelsPath": "",
    "validationApi": "none",
    "baseUrlRequired": false,
    "baseUrlHint": "可填写代理或兼容服务的完整 HTTPS 地址。",
    "configFields": []
  },
  {
    "id": "qwen-token-plan-individual",
    "label": "Qwen Token Plan Individual",
    "baseUrl": "https://token-plan.ap-southeast-1.maas.aliyuncs.com/compatible-mode/v1",
    "defaultModel": "qwen3.7-plus",
    "keyHint": "使用 Qwen Token Plan Individual 的 API Key；按对应账号权限及额度计费。",
    "modelsPath": "",
    "validationApi": "none",
    "baseUrlRequired": false,
    "baseUrlHint": "可填写代理或兼容服务的完整 HTTPS 地址。",
    "configFields": []
  },
  {
    "id": "radius",
    "label": "Radius",
    "baseUrl": "https://radius.pi.dev",
    "defaultModel": "auto",
    "keyHint": "使用 Radius API Key；连接时从所填网关读取可用模型，自动选择服务返回的首个可用模型。",
    "modelsPath": "",
    "validationApi": "none",
    "baseUrlRequired": false,
    "baseUrlHint": "可填写代理或兼容服务的完整 HTTPS 地址。",
    "configFields": []
  },
  {
    "id": "together",
    "label": "Together",
    "baseUrl": "https://api.together.ai/v1",
    "defaultModel": "MiniMaxAI/MiniMax-M3",
    "keyHint": "使用 Together 的 API Key；按对应账号权限及额度计费。",
    "modelsPath": "",
    "validationApi": "none",
    "baseUrlRequired": false,
    "baseUrlHint": "可填写代理或兼容服务的完整 HTTPS 地址。",
    "configFields": []
  },
  {
    "id": "vercel-ai-gateway",
    "label": "Vercel AI Gateway",
    "baseUrl": "https://ai-gateway.vercel.sh",
    "defaultModel": "alibaba/qwen-3-14b",
    "keyHint": "使用 Vercel AI Gateway 的 API Key；按对应账号权限及额度计费。",
    "modelsPath": "",
    "validationApi": "none",
    "baseUrlRequired": false,
    "baseUrlHint": "可填写代理或兼容服务的完整 HTTPS 地址。",
    "configFields": []
  },
  {
    "id": "xai",
    "label": "xAI",
    "baseUrl": "https://api.x.ai/v1",
    "defaultModel": "grok-4.3",
    "keyHint": "使用 xAI 的 API Key；按对应账号权限及额度计费。",
    "modelsPath": "",
    "validationApi": "none",
    "baseUrlRequired": false,
    "baseUrlHint": "可填写代理或兼容服务的完整 HTTPS 地址。",
    "configFields": []
  },
  {
    "id": "xiaomi-token-plan-ams",
    "label": "Xiaomi Token Plan AMS",
    "baseUrl": "https://token-plan-ams.xiaomimimo.com/v1",
    "defaultModel": "mimo-v2.6-pro",
    "keyHint": "使用 Xiaomi Token Plan AMS 的 API Key；按对应账号权限及额度计费。",
    "modelsPath": "",
    "validationApi": "none",
    "baseUrlRequired": false,
    "baseUrlHint": "可填写代理或兼容服务的完整 HTTPS 地址。",
    "configFields": []
  },
  {
    "id": "xiaomi-token-plan-sgp",
    "label": "Xiaomi Token Plan SGP",
    "baseUrl": "https://token-plan-sgp.xiaomimimo.com/v1",
    "defaultModel": "mimo-v2.6-pro",
    "keyHint": "使用 Xiaomi Token Plan SGP 的 API Key；按对应账号权限及额度计费。",
    "modelsPath": "",
    "validationApi": "none",
    "baseUrlRequired": false,
    "baseUrlHint": "可填写代理或兼容服务的完整 HTTPS 地址。",
    "configFields": []
  },
  {
    "id": "zai",
    "label": "Z.AI",
    "baseUrl": "https://api.z.ai/api/coding/paas/v4",
    "defaultModel": "glm-5.3",
    "keyHint": "使用 Z.AI 的 API Key；按对应账号权限及额度计费。",
    "modelsPath": "",
    "validationApi": "none",
    "baseUrlRequired": false,
    "baseUrlHint": "可填写代理或兼容服务的完整 HTTPS 地址。",
    "configFields": []
  }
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
