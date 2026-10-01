import { ChatGptOAuth } from './oauth/ChatGptOAuth';
import { NativeChatGptPlatform } from './oauth/NativeChatGptPlatform';
import { common } from '@kit.AbilityKit';
import { util } from '@kit.ArkTS';
import { CredentialRuntime } from '../credentials/CredentialRuntime';
import { AgentAccountStore } from './AgentAccountStore';
import { DeviceAgentAccountStorage } from './DeviceAgentAccountStorage';
import { AgentAccountInfo, AgentConnectionCredential } from './AgentAccount';
import { CodexOAuth, CodexLoginState } from './oauth/CodexOAuth';
import { OAuthCredential, clearOAuthCredential } from './oauth/OAuthCredential';
import { DeviceOAuthStorage } from './oauth/DeviceOAuthStorage';
import { NativeOAuthTransport } from './oauth/NativeOAuthTransport';
import { NetworkProxyRuntime } from '../network/NetworkProxyRuntime';

export class AgentAccountRuntime {
  private static instance?: AgentAccountStore;
  private static oauth?: CodexOAuth;
  private static chatgpt?: ChatGptOAuth;
  static configure(context: common.UIAbilityContext): void {
    if (AgentAccountRuntime.instance) return;
    CredentialRuntime.configure(context);
    const store = new AgentAccountStore(new DeviceAgentAccountStorage(context),
      CredentialRuntime.vault(), (): string => util.generateRandomUUID(true));
    NetworkProxyRuntime.configure(context);
    const oauth = new CodexOAuth(new NativeOAuthTransport(), (base64url: string): string => {
      let base64 = base64url.replace(/-/g, '+').replace(/_/g, '/');
      while (base64.length % 4) base64 += '=';
      return new util.TextDecoder('utf-8', { fatal: true }).decodeToString(new util.Base64Helper().decodeSync(base64));
    }, async (value: OAuthCredential, active: () => boolean): Promise<string> => (await store.saveOAuth(value, active)).id);
    const transport = new NativeOAuthTransport();
    const chatgpt = new ChatGptOAuth(transport, new NativeChatGptPlatform(context, transport),
      async (value: OAuthCredential, active: () => boolean): Promise<string> => (await store.saveOAuth(value, active)).id);
    store.configureOAuth(new DeviceOAuthStorage(context), (value: OAuthCredential): Promise<OAuthCredential> => value.chatgpt ? chatgpt.refresh(value) : oauth.refresh(value));
    // A transient storage failure must leave initialization retryable, not publish a half-configured store.
    AgentAccountRuntime.oauth = oauth; AgentAccountRuntime.chatgpt = chatgpt; AgentAccountRuntime.instance = store;
  }
  static store(): AgentAccountStore {
    if (!AgentAccountRuntime.instance) throw new Error('模型服务存储未初始化');
    return AgentAccountRuntime.instance;
  }
  static newId(): string { return 'account-' + util.generateRandomUUID(true); }
  private static login(): CodexOAuth { if (!AgentAccountRuntime.oauth) throw new Error('登录服务未初始化'); return AgentAccountRuntime.oauth; }
  static async beginChatGptLogin(): Promise<CodexLoginState> {
    const previous = await AgentAccountRuntime.store().chatGptRegistration();
    try { return await AgentAccountRuntime.chatgpt!.begin(previous); } finally { if (previous) clearOAuthCredential(previous); }
  }
  static chatGptLoginStatus(): CodexLoginState { return AgentAccountRuntime.chatgpt!.status(); }
  static subscribeChatGptLogin(listener: (state: CodexLoginState) => void): () => void { return AgentAccountRuntime.chatgpt!.subscribe(listener); }
  static cancelChatGptLogin(): void { AgentAccountRuntime.chatgpt?.cancel(); }
  static beginCodexLogin(): Promise<CodexLoginState> { return AgentAccountRuntime.login().begin(); }
  static codexLoginStatus(): CodexLoginState { return AgentAccountRuntime.login().status(); }
  static subscribeCodexLogin(listener: (state: CodexLoginState) => void): () => void { return AgentAccountRuntime.login().subscribe(listener); }
  static cancelCodexLogin(): void { AgentAccountRuntime.oauth?.cancel(); }
  static subscribe(listener: () => void): () => void { return AgentAccountRuntime.store().subscribe(listener); }
  static async logout(accountId: string): Promise<void> {
    AgentAccountRuntime.login().cancel(); AgentAccountRuntime.chatgpt?.cancel(); await AgentAccountRuntime.store().remove(accountId);
  }
  static setAllowedHosts(accountId: string, hostIds: string[]): Promise<AgentAccountInfo> {
    return AgentAccountRuntime.store().setAllowedHosts(accountId, hostIds);
  }
  static credentialForConnection(accountId: string, hostId?: string): Promise<AgentConnectionCredential> {
    return AgentAccountRuntime.store().credentialForConnection(accountId, hostId);
  }
}
