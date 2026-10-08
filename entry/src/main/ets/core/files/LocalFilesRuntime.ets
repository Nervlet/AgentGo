import { common } from '@kit.AbilityKit';
import { LocalWorkspaceStore } from './LocalWorkspaceStore';

/** The file gateway is shared by native workspace views and application tools. */
export class LocalFilesRuntime {
  private static files?: LocalWorkspaceStore;
  static configure(context: common.UIAbilityContext): void { if (!LocalFilesRuntime.files) LocalFilesRuntime.files = new LocalWorkspaceStore(context); }
  static store(): LocalWorkspaceStore { if (!LocalFilesRuntime.files) throw new Error('手机工作区尚未就绪'); return LocalFilesRuntime.files; }
  static dispose(): void { LocalFilesRuntime.files = undefined; }
}
