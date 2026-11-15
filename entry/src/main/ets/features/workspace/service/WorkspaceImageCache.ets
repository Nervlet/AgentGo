import { common } from '@kit.AbilityKit';
import { fileIo, fileUri } from '@kit.CoreFileKit';
import { util } from '@kit.ArkTS';
import { localized } from '../../../shared/i18n/Localization';
import { WorkspaceImageWriter } from './WorkspaceService';

/** One app-private image per retained workspace; views keep the URI across layout changes. */
export class WorkspaceImageCache implements WorkspaceImageWriter {
  private static prepared: boolean = false;
  private directory: string;
  private current: string = '';
  private disposed: boolean = false;
  constructor(context: common.UIAbilityContext) { this.directory = context.cacheDir + '/workspace-previews'; }
  private remove(path: string): void { try { fileIo.unlinkSync(path); } catch (_) {} }
  write(path: string, bytes: Uint8Array): string {
    if (this.disposed) throw new Error(localized($r('app.string.workspace_remote_read_cancelled_try_again')));
    if (!fileIo.accessSync(this.directory)) fileIo.mkdirSync(this.directory);
    if (!WorkspaceImageCache.prepared) {
      fileIo.listFileSync(this.directory).filter((name: string) => name.startsWith('image-'))
        .forEach((name: string) => this.remove(this.directory + '/' + name));
      WorkspaceImageCache.prepared = true;
    }
    const extension = path.split('.').pop()?.toLowerCase() ?? 'image';
    const destination = this.directory + '/image-' + util.generateRandomUUID(true) + '.' + extension;
    const file = fileIo.openSync(destination, fileIo.OpenMode.CREATE | fileIo.OpenMode.WRITE_ONLY | fileIo.OpenMode.TRUNC);
    try {
      let offset = 0;
      while (offset < bytes.length) {
        const count = fileIo.writeSync(file.fd, bytes.slice(offset).buffer as ArrayBuffer);
        if (count <= 0) throw new Error(localized($r('app.string.workspace_image_preview_failed')));
        offset += count;
      }
    } catch (error) { this.remove(destination); throw error as Error; }
    finally { fileIo.closeSync(file); }
    if (this.current) this.remove(this.current);
    this.current = destination;
    return fileUri.getUriFromPath(destination);
  }
  dispose(): void { this.disposed = true; if (this.current) this.remove(this.current); this.current = ''; }
}
