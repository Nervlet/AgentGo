import { localized } from '../../shared/i18n/Localization';
import { fileIo } from '@kit.CoreFileKit';
import { util } from '@kit.ArkTS';
import { TaskSurfaceSnapshot, TaskCardSettings, TaskCardList, decodeTaskSurface, emptyTaskSurface } from './TaskSurfaceModels';

interface TaskCardConfiguration { list: TaskCardList; temporary: boolean; }

/** A small atomic snapshot shared with the independent form process; it never contains conversation content. */
export class TaskSurfaceStore {
  private directory: string;
  constructor(filesDir: string) { this.directory = filesDir + '/task-surfaces'; }
  read(): TaskSurfaceSnapshot {
    try {
      const path = this.directory + '/summary.json';
      if (!fileIo.accessSync(path)) return emptyTaskSurface();
      if (fileIo.statSync(path).size > 65536) throw new Error(localized($r('app.string.application_task_status_record_is_too_large')));
      return decodeTaskSurface(fileIo.readTextSync(path));
    } catch (_) {
      const value = emptyTaskSurface(); value.primary.title = localized($r('app.string.application_awaiting_sync')); value.primary.label = localized($r('app.string.application_awaiting_sync'));
      value.primary.detail = localized($r('app.string.application_open_the_app_to_sync_task_status')); return value;
    }
  }
  write(value: TaskSurfaceSnapshot): void {
    if (!fileIo.accessSync(this.directory)) fileIo.mkdirSync(this.directory);
    const path = this.directory + '/summary.json';
    const bytes = new util.TextEncoder().encodeInto(JSON.stringify(value));
    const file = fileIo.openSync(path + '.tmp', fileIo.OpenMode.CREATE | fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.TRUNC);
    try {
      let offset = 0;
      while (offset < bytes.length) {
        const written = fileIo.writeSync(file.fd, bytes.slice(offset).buffer);
        if (written <= 0) throw new Error(localized($r('app.string.application_task_status_was_not_saved')));
        offset += written;
      }
      fileIo.fsyncSync(file.fd);
    } finally { fileIo.closeSync(file); }
    fileIo.renameSync(path + '.tmp', path);
  }
  private formPath(id: string): string {
    if (!/^[0-9]{1,32}$/.test(id)) throw new Error(localized($r('app.string.application_invalid_card_id')));
    return this.directory + '/forms/form-' + id;
  }
  registerForm(id: string, dimension?: number, temporary?: boolean, list?: TaskCardList): void {
    const path = this.formPath(id);
    if (!fileIo.accessSync(this.directory)) fileIo.mkdirSync(this.directory);
    const forms = this.directory + '/forms';
    if (!fileIo.accessSync(forms)) fileIo.mkdirSync(forms);
    if (dimension !== undefined || !fileIo.accessSync(path)) this.writeCardFile(path, dimension === 3 ? '3' : '2');
    if (temporary !== undefined || list !== undefined) {
      const current = this.formSettings(id);
      this.writeCardFile(path + '.config.json', JSON.stringify({ list: list ?? current.list, temporary: temporary ?? current.temporary } as TaskCardConfiguration));
    }
  }
  formDimension(id: string): number {
    const path = this.formPath(id);
    try {
      if (!fileIo.accessSync(path) || fileIo.statSync(path).size > 1) return 2;
      return fileIo.readTextSync(path) === '3' ? 3 : 2;
    } catch (_) { return 2; }
  }
  removeForm(id: string): void {
    const path = this.formPath(id); if (fileIo.accessSync(path)) fileIo.unlinkSync(path);
    if (fileIo.accessSync(path + '.config.json')) fileIo.unlinkSync(path + '.config.json');
  }
  private writeCardFile(path: string, value: string): void {
    const bytes = new util.TextEncoder().encodeInto(value);
    const file = fileIo.openSync(path + '.tmp', fileIo.OpenMode.CREATE | fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.TRUNC);
    try {
      let offset = 0;
      while (offset < bytes.length) {
        const written = fileIo.writeSync(file.fd, bytes.slice(offset).buffer);
        if (written <= 0) throw new Error(localized($r('app.string.application_card_settings_were_not_saved')));
        offset += written;
      }
      fileIo.fsyncSync(file.fd);
    } finally { fileIo.closeSync(file); }
    fileIo.renameSync(path + '.tmp', path);
  }
  formSettings(id: string): TaskCardSettings {
    const result: TaskCardSettings = { formId: id, dimension: this.formDimension(id), list: 'recent', temporary: false };
    const path = this.formPath(id) + '.config.json';
    try {
      if (!fileIo.accessSync(path) || fileIo.statSync(path).size > 1024) return result;
      const value = JSON.parse(fileIo.readTextSync(path)) as TaskCardConfiguration;
      if (value.list === 'pinned' || value.list === 'recent') result.list = value.list;
      if (typeof value.temporary === 'boolean') result.temporary = value.temporary;
    } catch (_) {}
    return result;
  }
  saveFormList(id: string, list: TaskCardList): void {
    const path = this.formPath(id);
    if (!fileIo.accessSync(path)) throw new Error(localized($r('app.string.application_this_card_was_removed')));
    if (list !== 'pinned' && list !== 'recent') throw new Error(localized($r('app.string.application_invalid_list_type')));
    const value: TaskCardConfiguration = { list, temporary: this.formSettings(id).temporary };
    this.writeCardFile(path + '.config.json', JSON.stringify(value));
  }
  forms(): string[] {
    const forms = this.directory + '/forms';
    if (!fileIo.accessSync(forms)) return [];
    return fileIo.listFileSync(forms).filter(name => /^form-[0-9]{1,32}$/.test(name)).map(name => name.slice(5));
  }
}
