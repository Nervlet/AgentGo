import { AgentAccountInfo } from '../AgentAccount';
import { LOCAL_MODEL_ORIGINS } from './LocalModelOrigins';
export function supportsLocalProvider(provider: string): boolean {
  return Object.keys(LOCAL_MODEL_ORIGINS).includes(provider) &&
    !['amazon-bedrock', 'github-copilot', 'google-vertex', 'radius'].includes(provider);
}
export function modelRequestAllowed(address: string, account: AgentAccountInfo): boolean {
  const match = /^(https?:\/\/[^/?#]+)(?:[/?]|$)/.exec(address);
  if (!match || /[\\\u0000-\u0020]/.test(address) || match[1].includes('@')) return false;
  const origin = match[1].toLowerCase();
  if (account.provider === 'openai-codex') return account.authType === 'oauth' &&
    (!account.baseUrl || account.baseUrl === 'https://chatgpt.com/backend-api') &&
    address === 'https://chatgpt.com/backend-api/codex/responses';
  if (account.provider === 'openai' && account.authType === 'oauth') return account.baseUrl === 'https://api.openai.com/v1' && address === 'https://api.openai.com/v1/responses';
  if (account.baseUrl) return origin === /^(https?:\/\/[^/?#]+)/.exec(account.baseUrl)?.[1].toLowerCase();
  const allowed = LOCAL_MODEL_ORIGINS[account.provider] ?? [];
  if (account.provider.startsWith('cloudflare-')) return ['https://api.cloudflare.com', 'https://gateway.ai.cloudflare.com'].includes(origin);
  return allowed.includes(origin);
}
