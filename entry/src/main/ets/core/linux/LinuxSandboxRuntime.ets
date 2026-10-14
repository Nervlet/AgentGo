import { localized } from '../../shared/i18n/Localization';
import { common } from '@kit.AbilityKit';
import { util } from '@kit.ArkTS';
import { readSettingsFile, writeSettingsFile } from '../storage/SettingsFile';
import { AppToolArgs } from '../agent/local/LocalAgentProtocol';
import { LinuxSandboxDisk, LinuxSandboxPersistence, LinuxSandboxSnapshot, linuxJobActive } from './LinuxSandboxModels';
import { LinuxSandboxService } from './LinuxSandboxService';
import { LinuxVirtualMachine } from './LinuxVirtualMachine';

class LinuxSandboxStore implements LinuxSandboxPersistence {
  private path: string;
  constructor(context: common.UIAbilityContext) { this.path = context.filesDir + '/linux-sandbox.json'; }
  load(): LinuxSandboxDisk | undefined { const value = readSettingsFile(this.path, 20 * 1024 * 1024); return value ? JSON.parse(value) as LinuxSandboxDisk : undefined; }
  save(value: LinuxSandboxDisk): void { writeSettingsFile(this.path, JSON.stringify(value)); }
}
/** Composition and App/Agent boundary; all state belongs to the service, never to a settings page. */
export class LinuxSandboxRuntime {
  private static current?: LinuxSandboxService;
  private static machine?: LinuxVirtualMachine;
  private static clients: Set<string> = new Set<string>();
  private static listeners: Set<() => void> = new Set<() => void>();
  private static activity: (active: boolean) => void = (_active: boolean): void => {};
  private static timer: number = -1;
  private static polling: boolean = false;
  private static failure: string = '';
  static configure(context: common.UIAbilityContext): void {
    if (!LinuxSandboxRuntime.current) {
      try { LinuxSandboxRuntime.machine = new LinuxVirtualMachine(context);
        LinuxSandboxRuntime.current = new LinuxSandboxService(LinuxSandboxRuntime.machine,
        new LinuxSandboxStore(context), (): string => util.generateRandomUUID(false), (): void => LinuxSandboxRuntime.changed()); }
      catch (_) { LinuxSandboxRuntime.failure = localized($r('app.string.workspace_could_not_read_local_linux_state_the_original')); }
    }
  }
  static service(): LinuxSandboxService { if (!LinuxSandboxRuntime.current) throw new Error(localized($r('app.string.workspace_local_linux_is_not_ready'))); return LinuxSandboxRuntime.current; }
  static vm(): LinuxVirtualMachine { if (!LinuxSandboxRuntime.machine) throw new Error(localized($r('app.string.workspace_local_linux_is_not_ready'))); return LinuxSandboxRuntime.machine; }
  static retain(id: string, active: boolean): void {
    if (active) LinuxSandboxRuntime.clients.add(id); else LinuxSandboxRuntime.clients.delete(id);
    LinuxSandboxRuntime.changed();
  }
  static subscribe(listener: () => void): () => void { LinuxSandboxRuntime.listeners.add(listener); return (): void => { LinuxSandboxRuntime.listeners.delete(listener); }; }
  private static changed(): void {
    const value = LinuxSandboxRuntime.current?.snapshot();
    LinuxSandboxRuntime.activity(value?.enabled === true && ((value?.activeJobs ?? 0) > 0 || value?.state === 'preparing' || LinuxSandboxRuntime.clients.size > 0));
    if ((value?.activeJobs ?? 0) > 0 && LinuxSandboxRuntime.timer === -1) {
      LinuxSandboxRuntime.timer = setInterval((): void => {
        if (LinuxSandboxRuntime.polling) return;
        LinuxSandboxRuntime.polling = true;
        LinuxSandboxRuntime.current?.refresh().catch((): void => {}).finally((): void => { LinuxSandboxRuntime.polling = false; });
      }, 2000);
    } else if ((value?.activeJobs ?? 0) === 0 && LinuxSandboxRuntime.timer !== -1) {
      clearInterval(LinuxSandboxRuntime.timer); LinuxSandboxRuntime.timer = -1;
    }
    LinuxSandboxRuntime.listeners.forEach((listener: () => void): void => listener());
  }
  static setActivity(listener: (active: boolean) => void): void { LinuxSandboxRuntime.activity = listener; LinuxSandboxRuntime.changed(); }
  static setAllowed(allowed: boolean): void { LinuxSandboxRuntime.current?.setAllowed(allowed); }
  static view(): LinuxSandboxSnapshot {
    if (LinuxSandboxRuntime.failure) return { enabled: false, revision: 0, state: 'error', message: LinuxSandboxRuntime.failure, installed: false, activeJobs: 0 };
    return LinuxSandboxRuntime.service().snapshot();
  }
  static forget(sessionId: string): void { LinuxSandboxRuntime.current?.forget(sessionId); }
  static assertIdle(sessionId: string): void {
    if (LinuxSandboxRuntime.current?.list(sessionId).some(linuxJobActive)) throw new Error(localized($r('app.string.workspace_local_commands_are_still_running_in_this_session')));
  }
  static async cancelSession(sessionId: string): Promise<void> {
    const service = LinuxSandboxRuntime.current; if (!service) return;
    for (const job of service.list(sessionId).filter(linuxJobActive)) await service.cancel(sessionId, job.id);
  }
  static async execute(name: string, args: AppToolArgs, sessionId: string, operationId: string): Promise<string> {
    const service = LinuxSandboxRuntime.service();
    if (name === 'local_exec') return JSON.stringify(service.submit(sessionId, operationId, args.command!, args.directory, args.timeoutSeconds));
    if (name === 'list_local_jobs') return JSON.stringify(service.list(sessionId));
    if (name === 'read_local_job') return JSON.stringify(await service.read(sessionId, args.jobId!, args.offset, args.limit));
    if (name === 'cancel_local_job') return JSON.stringify(await service.cancel(sessionId, args.jobId!));
    throw new Error(localized($r('app.string.workspace_unknown_local_linux_tool')));
  }
}
