import { common } from '@kit.AbilityKit';
import { fileIo } from '@kit.CoreFileKit';
import { util } from '@kit.ArkTS';
import {
  TerminalPreferences, copyTerminalPreferences, defaultTerminalPreferences, validTerminalPreferences
} from '../model/TerminalPreferences';

/** Small, independent appearance settings. Writes commit before the live preference changes. */
export class TerminalPreferencesStore {
  private path: string;
  private current: TerminalPreferences = defaultTerminalPreferences();
  private loaded: boolean = false;

  constructor(context: common.UIAbilityContext) { this.path = context.filesDir + '/terminal-preferences-v1.json'; }

  load(): TerminalPreferences {
    if (!this.loaded) {
      if (fileIo.accessSync(this.path)) {
        if (fileIo.statSync(this.path).size > 4096) throw new Error('终端外观配置过大，原文件已保留');
        let value: TerminalPreferences;
        try { value = JSON.parse(fileIo.readTextSync(this.path)) as TerminalPreferences; }
        catch (_) { throw new Error('终端外观配置无法读取，请重新选择字体'); }
        if (!validTerminalPreferences(value)) throw new Error('终端外观配置无效，请重新选择字体');
        this.current = copyTerminalPreferences(value);
      }
      this.loaded = true;
    }
    return copyTerminalPreferences(this.current);
  }

  save(value: TerminalPreferences): void {
    if (!validTerminalPreferences(value)) throw new Error('请选择支持的字体和 12–22 号字号');
    const next = copyTerminalPreferences(value);
    const bytes = new util.TextEncoder().encodeInto(JSON.stringify(next));
    const file = fileIo.openSync(this.path + '.tmp', fileIo.OpenMode.CREATE | fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.TRUNC);
    try {
      let offset: number = 0;
      while (offset < bytes.length) {
        const written = fileIo.writeSync(file.fd, bytes.slice(offset).buffer);
        if (written <= 0) throw new Error('终端外观尚未保存，请重试');
        offset += written;
      }
      fileIo.fsyncSync(file.fd);
    } finally { fileIo.closeSync(file); }
    fileIo.renameSync(this.path + '.tmp', this.path);
    this.current = next; this.loaded = true;
  }
}
