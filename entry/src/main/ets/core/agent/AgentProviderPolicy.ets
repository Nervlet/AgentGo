import { BUILD_MODE_NAME, PRODUCT_NAME } from 'BuildProfile';
import { localized } from '../../shared/i18n/Localization';
import { AgentModel } from './AgentProtocol';

/** The 1.2.4 AppGallery release scope. New catalog entries require an explicit release decision. */
const appGalleryProviders: string[] = [
  'deepseek', 'moonshotai-cn', 'kimi-coding', 'minimax-cn', 'zai-coding-cn', 'qwen-token-plan-cn',
  'qwen-token-plan-individual-cn', 'xiaomi', 'xiaomi-token-plan-cn', 'ant-ling', 'opencode-go',
  'minimax', 'moonshotai', 'zai', 'qwen-token-plan', 'qwen-token-plan-individual', 'xiaomi-token-plan-ams', 'xiaomi-token-plan-sgp'
];

function isAppGalleryRelease(product: string, buildMode: string): boolean { return product !== 'dev' && buildMode === 'release'; }
export function codexServiceAvailable(product: string, buildMode: string): boolean { return !isAppGalleryRelease(product, buildMode); }
const appGalleryRelease: boolean = isAppGalleryRelease(PRODUCT_NAME, BUILD_MODE_NAME);
export const CODEX_SERVICE_AVAILABLE: boolean = !appGalleryRelease;

export function allowedModelProviders(): string[] | undefined { return appGalleryRelease ? appGalleryProviders.slice() : undefined; }
export function modelProviderAvailable(provider: string): boolean { return !appGalleryRelease || appGalleryProviders.includes(provider); }
export function modelChoiceAvailable(model: AgentModel): boolean { return modelProviderAvailable(model.provider); }
export function modelServiceUnavailable(): Error { return new Error(localized($r('app.string.agent_model_service_not_available'))); }
export function requireAvailableModel(model?: AgentModel): void {
  if (model && !modelChoiceAvailable(model)) throw modelServiceUnavailable();
}

export interface ProviderAccountRef { provider: string; }
/** Keep ineligible historical configurations intact without offering or executing them. */
export function selectableAccounts<T extends ProviderAccountRef>(accounts: T[]): T[] {
  return appGalleryRelease ? accounts.filter((account: T) => modelProviderAvailable(account.provider)) : accounts;
}
