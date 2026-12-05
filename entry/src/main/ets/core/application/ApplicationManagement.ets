import { localized } from '../../shared/i18n/Localization';
import { PersistedWorkbench, ProjectProfile, TaskSession, newGlobalTask, newProjectTask, reusableGlobalDraft, reusableProjectDraft } from '../workspace/WorkbenchModels';
import { saveProjectProfile, renameTask, renameProject, copyTaskSession } from '../workspace/WorkbenchManagement';
import { SetupDraft, finishSetup } from '../workspace/Onboarding';
import { attachSetupTerminal } from '../workspace/TerminalHandoff';

export interface ManagementContext {
  snapshot: () => PersistedWorkbench;
  commit: (base: PersistedWorkbench, next: PersistedWorkbench) => Promise<void>;
  ready: () => boolean;
  deleteSessions: (ids: string[], single: boolean) => Promise<void>;
}
/** Coordinates business validation and persistence; navigation remains with the UI. */
export class ApplicationManagement {
  private context: ManagementContext;
  private creationQueue: Promise<void> = Promise.resolve();
  private lastSendOrder: number = 0;
  constructor(context: ManagementContext) { this.context = context; }
  private requireReady(): void { if (!this.context.ready()) throw new Error(localized($r('app.string.application_workbench_is_not_ready'))); }
  createSession(projectId?: string, title?: string, reuseDraft: boolean = false, selectedId: string = '', requestedId: string = ''): Promise<TaskSession> {
    const result = this.creationQueue.then(() => this.create(projectId, title, reuseDraft, selectedId, requestedId));
    this.creationQueue = result.then((): void => {}, (): void => {}); return result;
  }
  private async create(projectId?: string, title?: string, reuseDraft: boolean = false, selectedId: string = '', requestedId: string = ''): Promise<TaskSession> {
    this.requireReady(); const before = this.context.snapshot(); let task: TaskSession;
    if (requestedId && (requestedId.length > 100 || /[\s\0]/.test(requestedId))) throw new Error(localized($r('app.string.application_invalid_chat_id')));
    const retained = requestedId ? before.tasks.find((value: TaskSession) => value.id === requestedId) : undefined;
    if (retained) {
      if (retained.archived || retained.projectId !== projectId) throw new Error(localized($r('app.string.application_the_chat_to_restore_changed_check_it_again')));
      return retained;
    }
    if (!projectId) task = (reuseDraft ? reusableGlobalDraft(before.tasks, selectedId) : undefined) ?? newGlobalTask();
    else {
      const project = before.projects.find((value: ProjectProfile) => value.id === projectId);
      const location = project?.locations.find((value) => !value.retired);
      const host = before.hosts.find((value) => value.id === location?.hostId && !value.removed);
      if (!project || !location || !host) throw new Error(localized($r('app.string.application_project_connection_is_unavailable_check_the_ssh_connection')));
      task = (reuseDraft ? reusableProjectDraft(before.tasks, project, location, selectedId) : undefined) ?? newProjectTask(project, location, host, localized($r('app.string.application_new_chat')));
    }
    if (title) { const name = title.trim(); if (!name || name.length > 80 || /[\r\n\0]/.test(name)) throw new Error(localized($r('app.string.application_enter_a_valid_chat_name'))); task = copyTaskSession(task); task.title = name; task.titleSource = 'manual'; }
    if (requestedId) { task = copyTaskSession(task); task.id = requestedId; }
    const previous = before.tasks.find((value: TaskSession) => value.id === task.id);
    if (!previous || previous.title !== task.title || previous.titleSource !== task.titleSource) {
      const next = this.context.snapshot(); next.tasks = previous ? next.tasks.map((value: TaskSession) => value.id === task.id ? task : value) : [task].concat(next.tasks);
      await this.context.commit(before, next);
    }
    return task;
  }
  async sendAndRemember(task: TaskSession, operation: () => Promise<void>, hasMessage: boolean = false,
    completionGuard?: () => boolean): Promise<void> {
    this.requireReady();
    const hasContent = hasMessage || !!task.draft.trim() || !!task.attachments?.some((file) => file.status === 'ready');
    const maximum = this.context.snapshot().tasks.reduce((value: number, item: TaskSession) => Math.max(value, item.lastSentOrder ?? 0), this.lastSendOrder);
    const order = hasContent && maximum < Number.MAX_SAFE_INTEGER ? maximum + 1 : 0;
    if (order) this.lastSendOrder = order;
    await operation(); if (!order || !this.context.ready() || completionGuard && !completionGuard()) return;
    const before = this.context.snapshot(); const current = before.tasks.find((value: TaskSession) => value.id === task.id);
    if (!current || current.archived || current.hostId !== task.hostId || current.directory !== task.directory || (current.lastSentOrder ?? 0) >= order) return;
    const saved = copyTaskSession(current); saved.lastSentOrder = order;
    const next = this.context.snapshot(); next.tasks = next.tasks.map((value: TaskSession) => value.id === task.id ? saved : value);
    await this.context.commit(before, next);
  }
  async saveProject(project: ProjectProfile): Promise<void> {
    this.requireReady(); const before = this.context.snapshot();
    const existing = before.projects.find((value: ProjectProfile) => value.id === project.id);
    const name = project.name.trim();
    if (!name || name.length > 80 || /[\r\n\0]/.test(name)) throw new Error(localized($r('app.string.application_enter_a_valid_project_name')));
    if (existing?.locations.length && JSON.stringify(existing.locations) !== JSON.stringify(project.locations)) throw new Error(localized($r('app.string.application_create_a_new_project_to_change_the_host_or_directory')));
    if (project.locations.length !== 1 || !existing && !before.hosts.some(host =>
      host.id === project.locations[0].hostId && !host.removed && host.localEnvironment !== 'hishell'))
      throw new Error(localized($r('app.string.application_choose_a_valid_ssh_connection_and_project_location')));
    await this.context.commit(before, saveProjectProfile(before, { id: project.id, name, locations: project.locations.slice(), defaultLocationId: project.defaultLocationId }));
  }
  async completeSetup(draft: SetupDraft, terminalId: string): Promise<void> {
    this.requireReady();
    const before = this.context.snapshot();
    // Keep the authenticated terminal, project and initial session in one durable change.
    await this.context.commit(before, attachSetupTerminal(finishSetup(before, draft), terminalId));
  }
  async rename(kind: string, id: string, name: string, baselineName?: string): Promise<void> {
    this.requireReady(); const before = this.context.snapshot();
    const existingName = kind === 'project' ? before.projects.find((value: ProjectProfile) => value.id === id)?.name :
      before.tasks.find((value: TaskSession) => value.id === id)?.title;
    if (existingName === undefined) throw new Error(localized($r('app.string.application_record_no_longer_exists_read_it_again')));
    if (baselineName !== undefined && existingName !== baselineName) throw new Error(localized($r('app.string.application_the_name_changed_elsewhere_your_input_is_preserved_read_it_again_')));
    await this.context.commit(before, kind === 'project' ? renameProject(before, id, name) : renameTask(before, id, name));
  }
  async deleteSessions(ids: string[], single: boolean = false): Promise<void> {
    this.requireReady(); if (!ids.length) throw new Error(localized($r('app.string.application_specify_chats_to_delete')));
    await this.context.deleteSessions(ids, single);
  }
}
