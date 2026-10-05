import { common } from '@kit.AbilityKit';
import { fileIo } from '@kit.CoreFileKit';
import { util } from '@kit.ArkTS';
import { StandardSavePreference } from './RemoteWorkspaceController';

const MAX_BYTES = 4096;
interface RemoteEditorPreferenceFile { standardSaveAccepted?: boolean; }

/** Remembers the one-time acceptance of the atomic-save limitations of the remote editor. */
export class RemoteEditorPreferences implements StandardSavePreference {
  private path: string;
  private acceptedValue: boolean = false;
  private loaded: boolean = false;
  constructor(context: common.UIAbilityContext) { this.path = context.filesDir + '/remote-editor-preferences-v1.json'; }
  accepted(): boolean {
    if (!this.loaded) {
      if (fileIo.accessSync(this.path)) {
        if (fileIo.statSync(this.path).size > MAX_BYTES) throw new Error('远端编辑器配置过大，原文件已保留');
        let value: RemoteEditorPreferenceFile;
        try { value = JSON.parse(fileIo.readTextSync(this.path)) as RemoteEditorPreferenceFile; }
        catch (_) { throw new Error('远端编辑器配置无法读取'); }
        this.acceptedValue = value?.standardSaveAccepted === true;
      }
      this.loaded = true;
    }
    return this.acceptedValue;
  }
  accept(): void {
    if (this.loaded && this.acceptedValue) return;
    const bytes = new util.TextEncoder().encodeInto(JSON.stringify({ standardSaveAccepted: true } as RemoteEditorPreferenceFile));
    const file = fileIo.openSync(this.path + '.tmp', fileIo.OpenMode.CREATE | fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.TRUNC);
    try {
      let offset: number = 0;
      while (offset < bytes.length) {
        const written = fileIo.writeSync(file.fd, bytes.slice(offset).buffer);
        if (written <= 0) throw new Error('保存限制确认未能写入');
        offset += written;
      }
      fileIo.fsyncSync(file.fd);
    } finally { fileIo.closeSync(file); }
    fileIo.renameSync(this.path + '.tmp', this.path);
    this.acceptedValue = true; this.loaded = true;
  }
}
