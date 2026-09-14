import { common } from '@kit.AbilityKit';
import { util } from '@kit.ArkTS';
import { CredentialRuntime } from '../credentials/CredentialRuntime';
import { AgentAccountStore } from './AgentAccountStore';
import { DeviceAgentAccountStorage } from './DeviceAgentAccountStorage';

export class AgentAccountRuntime {
  private static instance?: AgentAccountStore;
  static configure(context: common.UIAbilityContext): void {
    if (AgentAccountRuntime.instance) return;
    CredentialRuntime.configure(context);
    AgentAccountRuntime.instance = new AgentAccountStore(new DeviceAgentAccountStorage(context),
      CredentialRuntime.vault(), (): string => util.generateRandomUUID(true));
  }
  static store(): AgentAccountStore {
    if (!AgentAccountRuntime.instance) throw new Error('模型服务存储未初始化');
    return AgentAccountRuntime.instance;
  }
  static newId(): string { return 'account-' + util.generateRandomUUID(true); }
}
