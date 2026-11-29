import { BUILD_MODE_NAME, PRODUCT_NAME } from 'BuildProfile';

/**
 * The AppGallery build does not provide the ChatGPT sign-in (OpenAI Codex) model service.
 * Dev builds keep it, and debug builds of the stable package still allow local testing.
 */
export function codexServiceAvailable(product: string, buildMode: string): boolean {
  return product === 'dev' || buildMode !== 'release';
}
export const CODEX_SERVICE_AVAILABLE: boolean = codexServiceAvailable(PRODUCT_NAME, BUILD_MODE_NAME);

export interface ProviderAccountRef { provider: string; }
/** Accounts that may be listed or selected for a run; reviewed builds drop Codex entirely. */
export function selectableAccounts<T extends ProviderAccountRef>(accounts: T[]): T[] {
  return CODEX_SERVICE_AVAILABLE ? accounts : accounts.filter((account: T) => account.provider !== 'openai-codex');
}
