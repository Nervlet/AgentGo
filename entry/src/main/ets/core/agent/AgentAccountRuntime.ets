import { AgentModelPreferences } from './AgentModelPreferences';
import { localized } from '../../shared/i18n/Localization';
import { common } from '@kit.AbilityKit';
import { util } from '@kit.ArkTS';
import { CredentialRuntime } from '../credentials/CredentialRuntime';
import { AgentAccountStore } from './AgentAccountStore';
import { DeviceAgentAccountStorage } from './DeviceAgentAccountStorage';
import { AgentConnectionCredential } from './AgentAccount';
import { CodexOAuth, CodexLoginState } from './oauth/CodexOAuth';
import { CODEX_SERVICE_AVAILABLE } from './AgentProviderPolicy';
import { OAuthCredential } from './oauth/OAuthCredential';
import { DeviceOAuthStorage } from './oauth/DeviceOAuthStorage';
import { NativeOAuthTransport } from './oauth/NativeOAuthTransport';
import { NetworkProxyRuntime } from '../network/NetworkProxyRuntime';

export class AgentAccountRuntime {
  private static instance?: AgentAccountStore;
  private static oauth?: CodexOAuth;
  static configure(context: common.UIAbilityContext): void {
    if (AgentAccountRuntime.instance) return;
    CredentialRuntime.configure(context); AgentModelPreferences.configure(context);
    const store = new AgentAccountStore(new DeviceAgentAccountStorage(context),
      CredentialRuntime.vault(), (): string => util.generateRandomUUID(true));
    NetworkProxyRuntime.configure(context);
    const oauth = new CodexOAuth(new NativeOAuthTransport(), (base64url: string): string => {
      let base64 = base64url.replace(/-/g, '+').replace(/_/g, '/');
      while (base64.length % 4) base64 += '=';
      return new util.TextDecoder('utf-8', { fatal: true }).decodeToString(new util.Base64Helper().decodeSync(base64));
    }, async (value: OAuthCredential, active: () => boolean): Promise<string> => (await store.saveOAuth(value, active)).id);
    store.configureOAuth(new DeviceOAuthStorage(context), (value: OAuthCredential): Promise<OAuthCredential> => oauth.refresh(value));
    // A transient storage failure must leave initialization retryable, not publish a half-configured store.
    AgentAccountRuntime.oauth = oauth; AgentAccountRuntime.instance = store;
  }
  static store(): AgentAccountStore {
    if (!AgentAccountRuntime.instance) throw new Error(localized($r('app.string.agent_model_service_storage_is_not_initialized_24')));
    return AgentAccountRuntime.instance;
  }
  private static login(): CodexOAuth { if (!AgentAccountRuntime.oauth) throw new Error(localized($r('app.string.agent_sign_in_service_is_not_initialized_25'))); return AgentAccountRuntime.oauth; }
  static beginCodexLogin(): Promise<CodexLoginState> {
    if (!CODEX_SERVICE_AVAILABLE) return Promise.reject(new Error(localized($r('app.string.agent_model_service_not_available'))));
    return AgentAccountRuntime.login().begin();
  }
  static codexLoginStatus(): CodexLoginState { return AgentAccountRuntime.login().status(); }
  static subscribeCodexLogin(listener: (state: CodexLoginState) => void): () => void { return AgentAccountRuntime.login().subscribe(listener); }
  static cancelCodexLogin(): void { AgentAccountRuntime.oauth?.cancel(); }
  static subscribe(listener: () => void): () => void { return AgentAccountRuntime.store().subscribe(listener); }
  static async logout(accountId: string, expectedUpdatedAt?: number): Promise<void> {
    AgentAccountRuntime.login().cancel(); await AgentAccountRuntime.store().remove(accountId, expectedUpdatedAt);
  }
  static credentialForConnection(accountId: string, hostId?: string): Promise<AgentConnectionCredential> {
    return AgentAccountRuntime.store().credentialForConnection(accountId, hostId);
  }
}
