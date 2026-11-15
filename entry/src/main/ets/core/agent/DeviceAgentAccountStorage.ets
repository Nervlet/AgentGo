import { localized } from '../../shared/i18n/Localization';
import { common } from '@kit.AbilityKit';
import { fileIo } from '@kit.CoreFileKit';
import { util } from '@kit.ArkTS';
import { AgentAccountInfo, AgentAccountStorage, copyAgentAccount } from './AgentAccount';
import { SyncChanges } from '../sync/SyncChanges';

/** Public account metadata only; never serialize form state or credential values here. */
export class DeviceAgentAccountStorage implements AgentAccountStorage {
  private path: string;
  constructor(context: common.UIAbilityContext) { this.path = context.filesDir + '/agent-accounts-v1.json'; }
  async read(): Promise<AgentAccountInfo[]> {
    if (!fileIo.accessSync(this.path)) return [];
    if (fileIo.statSync(this.path).size > 1000000) throw new Error(localized($r('app.string.agent_model_service_file_is_too_large_281')));
    return JSON.parse(fileIo.readTextSync(this.path)) as AgentAccountInfo[];
  }
  async write(accounts: AgentAccountInfo[]): Promise<void> {
    const bytes = new util.TextEncoder().encodeInto(JSON.stringify(accounts.map((account: AgentAccountInfo) => copyAgentAccount(account))));
    if (bytes.length > 1000000) throw new Error(localized($r('app.string.agent_model_service_storage_is_full_282')));
    const file = fileIo.openSync(this.path + '.tmp', fileIo.OpenMode.CREATE | fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.TRUNC);
    try {
      let offset: number = 0;
      while (offset < bytes.length) {
        const part = bytes.slice(offset);
        const written = fileIo.writeSync(file.fd, part.buffer);
        if (written <= 0) throw new Error(localized($r('app.string.agent_could_not_write_account_configuration_283')));
        offset += written;
      }
      fileIo.fsyncSync(file.fd);
    } finally { fileIo.closeSync(file); }
    fileIo.renameSync(this.path + '.tmp', this.path);
    SyncChanges.saved();
  }
}
