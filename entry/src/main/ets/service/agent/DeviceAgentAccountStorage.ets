import { common } from '@kit.AbilityKit';
import { fileIo } from '@kit.CoreFileKit';
import { util } from '@kit.ArkTS';
import { AgentAccountInfo, AgentAccountStorage, copyAgentAccount } from '../../model/AgentAccount';

/** Public account metadata only; never serialize form state or credential values here. */
export class DeviceAgentAccountStorage implements AgentAccountStorage {
  private path: string;
  constructor(context: common.UIAbilityContext) { this.path = context.filesDir + '/agent-accounts-v1.json'; }
  async read(): Promise<AgentAccountInfo[]> {
    if (!fileIo.accessSync(this.path)) return [];
    if (fileIo.statSync(this.path).size > 1000000) throw new Error('模型账号文件过大');
    return JSON.parse(fileIo.readTextSync(this.path)) as AgentAccountInfo[];
  }
  async write(accounts: AgentAccountInfo[]): Promise<void> {
    const bytes = new util.TextEncoder().encodeInto(JSON.stringify(accounts.map((account: AgentAccountInfo) => copyAgentAccount(account))));
    if (bytes.length > 1000000) throw new Error('模型账号存储空间已满');
    const file = fileIo.openSync(this.path + '.tmp', fileIo.OpenMode.CREATE | fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.TRUNC);
    try {
      let offset: number = 0;
      while (offset < bytes.length) {
        const part = bytes.slice(offset);
        const written = fileIo.writeSync(file.fd, part.buffer);
        if (written <= 0) throw new Error('账号配置未能写入');
        offset += written;
      }
      fileIo.fsyncSync(file.fd);
    } finally { fileIo.closeSync(file); }
    fileIo.renameSync(this.path + '.tmp', this.path);
  }
}
