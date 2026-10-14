import { localized } from '../../shared/i18n/Localization';
import { common } from '@kit.AbilityKit';
import { LocalWorkspaceStore } from './LocalWorkspaceStore';

/** The file gateway is shared by native workspace views and application tools. */
export class LocalFilesRuntime {
  private static files?: LocalWorkspaceStore;
  static configure(context: common.UIAbilityContext): void { if (!LocalFilesRuntime.files) LocalFilesRuntime.files = new LocalWorkspaceStore(context); }
  static store(): LocalWorkspaceStore { if (!LocalFilesRuntime.files) throw new Error(localized($r('app.string.workspace_phone_workspace_is_not_ready'))); return LocalFilesRuntime.files; }
  static dispose(): void { LocalFilesRuntime.files = undefined; }
}
