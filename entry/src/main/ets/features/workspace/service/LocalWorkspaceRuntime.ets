import { common } from '@kit.AbilityKit';
import { LocalWorkspaceStore } from '../../../core/files/LocalWorkspaceStore';
import { LocalWorkspaceController } from './LocalWorkspaceController';
export class LocalWorkspaceRuntime {
  private static files?: LocalWorkspaceStore;
  private static state?: LocalWorkspaceController;
  static configure(context: common.UIAbilityContext): void {
    if (LocalWorkspaceRuntime.files) return;
    LocalWorkspaceRuntime.files = new LocalWorkspaceStore(context); LocalWorkspaceRuntime.state = new LocalWorkspaceController(LocalWorkspaceRuntime.files);
  }
  static store(): LocalWorkspaceStore { if (!LocalWorkspaceRuntime.files) throw new Error('手机工作区尚未就绪'); return LocalWorkspaceRuntime.files; }
  static controller(): LocalWorkspaceController { if (!LocalWorkspaceRuntime.state) throw new Error('手机工作区尚未就绪'); return LocalWorkspaceRuntime.state; }
  static dispose(): void { LocalWorkspaceRuntime.state?.dispose(); LocalWorkspaceRuntime.state = undefined; LocalWorkspaceRuntime.files = undefined; }
}
