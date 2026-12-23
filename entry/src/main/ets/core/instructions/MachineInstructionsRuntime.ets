import { localized } from '../../shared/i18n/Localization';
import { REMOTE_ENVIRONMENT } from '../../shared/model/RuntimeEnvironment';
import { LocalInstructionsStore } from './LocalInstructionsStore';
import { common } from '@kit.AbilityKit';
import { SshExecChannel, SshExecResult } from '../ssh/SshExecChannel';
import { SshConnectionState } from '../ssh/SshConnectionState';
import { nativeSshDataTransport } from '../ssh/SshCore';
import { KnownHostsStore } from '../ssh/KnownHostsStore';
import { CredentialRuntime } from '../credentials/CredentialRuntime';
import { MachineInstructionsTarget, MachineInstructionsDocument, MachineInstructionsError, validateInstructionsTarget,
  validateInstructionsRevision, instructionsContentBytes, copyInstructionsDocument, InstructionsReadCancellation } from './MachineInstructionsModels';
import { instructionsCommand, parseInstructionsReply } from './MachineInstructionsProtocol';

type InstructionsListener = (target: MachineInstructionsTarget, document: MachineInstructionsDocument) => void;
interface InstructionsRequest { action: string; content?: string; expectedRevision?: string; }

/** Shared by the settings editor and App tools; neither path bypasses SSH trust or revision checks. */
export class MachineInstructionsRuntime {
  private static instance?: MachineInstructionsRuntime;
  private trust: KnownHostsStore;
  private local: LocalInstructionsStore;
  private queues: Map<string, Promise<void>> = new Map<string, Promise<void>>();
  private channels: Set<SshExecChannel> = new Set<SshExecChannel>();
  private listeners: Set<InstructionsListener> = new Set<InstructionsListener>();
  private closed: boolean = false;
  private constructor(context: common.UIAbilityContext) {
    CredentialRuntime.configure(context); this.trust = new KnownHostsStore(context); this.local = new LocalInstructionsStore(context);
  }
  static configure(context: common.UIAbilityContext): void {
    if (!MachineInstructionsRuntime.instance) MachineInstructionsRuntime.instance = new MachineInstructionsRuntime(context);
  }
  private static current(): MachineInstructionsRuntime {
    if (!MachineInstructionsRuntime.instance || MachineInstructionsRuntime.instance.closed)
      throw new MachineInstructionsError('NOT_READY', localized($r('app.string.settings_core_machine_instructions_service_is_not_initialized_179')));
    return MachineInstructionsRuntime.instance;
  }
  static subscribe(listener: InstructionsListener): () => void {
    const current = MachineInstructionsRuntime.current(); current.listeners.add(listener);
    return (): void => { current.listeners.delete(listener); };
  }
  static read(target: MachineInstructionsTarget, cancellation?: InstructionsReadCancellation): Promise<MachineInstructionsDocument> {
    const current = MachineInstructionsRuntime.current(); const snapshot = validateInstructionsTarget(target);
    return current.serial(snapshot, (): Promise<MachineInstructionsDocument> => current.execute(snapshot, { action: 'read' }, cancellation), cancellation);
  }
  static write(target: MachineInstructionsTarget, content: string, expectedRevision: string): Promise<MachineInstructionsDocument> {
    const current = MachineInstructionsRuntime.current(); const snapshot = validateInstructionsTarget(target);
    instructionsContentBytes(content); validateInstructionsRevision(expectedRevision);
    return current.serial(snapshot, (): Promise<MachineInstructionsDocument> => current.execute(snapshot,
      { action: 'write', content, expectedRevision }));
  }
  static dispose(): void {
    const current = MachineInstructionsRuntime.instance; MachineInstructionsRuntime.instance = undefined;
    if (!current) return;
    current.closed = true; current.listeners.clear(); current.channels.forEach((channel: SshExecChannel) => channel.close()); current.channels.clear();
  }
  private serial(target: MachineInstructionsTarget, operation: () => Promise<MachineInstructionsDocument>, cancellation?: InstructionsReadCancellation): Promise<MachineInstructionsDocument> {
    const key = target.host ? JSON.stringify([target.host.hostname, target.host.port, target.host.username]) : 'local';
    const previous = this.queues.get(key) ?? Promise.resolve();
    const result = previous.then(async (): Promise<MachineInstructionsDocument> => {
      if (this.closed) throw new MachineInstructionsError('CLOSED', localized($r('app.string.settings_core_machine_instructions_reading_canceled_try_again_180')));
      cancellation?.check();
      const document = await operation(); cancellation?.check();
      if (!this.closed) this.listeners.forEach((listener: InstructionsListener): void => {
        try { listener(validateInstructionsTarget(target), copyInstructionsDocument(document)); } catch (_) {}
      });
      return copyInstructionsDocument(document);
    });
    const tail = result.then((): void => {}, (): void => {}); this.queues.set(key, tail);
    tail.then((): void => { if (this.queues.get(key) === tail) this.queues.delete(key); });
    return result;
  }
  private async execute(target: MachineInstructionsTarget, request: InstructionsRequest, cancellation?: InstructionsReadCancellation): Promise<MachineInstructionsDocument> {
    if (!target.host) return request.action === 'write' ? this.local.write(request.content!, request.expectedRevision!) : this.local.read();
    if (target.host.localEnvironment !== 'hishell' && !target.host.credentialId) throw new MachineInstructionsError('AUTH_REQUIRED', localized($r('app.string.settings_core_save_login_credentials_for_this_machine_in_ssh_connections_f_181')));
    let interaction = ''; let timer = -1; let stopCancelling: (() => void) | undefined;
    const channel = new SshExecChannel(nativeSshDataTransport(), this.trust, CredentialRuntime.connections(),
      (state: SshConnectionState): void => {
        if (state.requiresInteraction && (state.phase === 'verify' || state.phase === 'auth')) {
          interaction = localized($r('app.string.settings_core_connect_this_machine_in_the_workbench_first_confirm_its_fing_182'));
          channel.close();
        }
      });
    this.channels.add(channel);
    try {
      const operation = (async (): Promise<SshExecResult> => {
        await channel.open(target.host!, instructionsCommand(REMOTE_ENVIRONMENT, target.host?.localEnvironment === 'hishell'));
        await channel.ready;
        if (this.closed) throw new MachineInstructionsError('CLOSED', localized($r('app.string.settings_core_machine_instructions_reading_canceled_try_again_180')));
        const transfer = (async (): Promise<SshExecResult> => {
          await channel.send(JSON.stringify(request)); await channel.finishInput(); return await channel.done;
        })();
        // A missing interpreter can exit before accepting stdin; keep its exit code.
        return await Promise.race<SshExecResult>([channel.done, transfer]);
      })();
      const cancelled = new Promise<SshExecResult>((_resolve, reject) => {
        stopCancelling = cancellation?.subscribe((): void => {
          reject(new MachineInstructionsError('CANCELLED', localized($r('app.string.settings_core_machine_instructions_reading_canceled_149')))); channel.close();
        });
      });
      const result = await Promise.race<SshExecResult>([operation, cancelled, new Promise<SshExecResult>((_resolve, reject) => {
        timer = setTimeout((): void => {
          reject(new MachineInstructionsError('TIMEOUT', request.action === 'write' ?
            localized($r('app.string.settings_core_save_response_timed_out_reload_to_check_whether_it_was_saved_183')) : localized($r('app.string.settings_core_read_timed_out_check_the_ssh_connection_and_retry_184'))));
          channel.close();
        }, 45000);
      })]);
      if (result.exitCode === 127 || /python3.*(not found|command not found|No such file)/i.test(result.stderr))
        throw new MachineInstructionsError('PYTHON_REQUIRED', localized($r('app.string.settings_core_python_3_was_not_found_remotely_install_python_3_on_that_mac_185')));
      if (result.exitCode !== 0) throw new MachineInstructionsError('REMOTE_FAILED', localized($r('app.string.settings_core_remote_file_action_incomplete_check_the_ssh_connection_and_f_186')));
      return parseInstructionsReply(result.stdout);
    } catch (error) {
      cancellation?.check();
      if (interaction) throw new MachineInstructionsError('AUTH_REQUIRED', interaction);
      if ((error as MachineInstructionsError).code) throw error as MachineInstructionsError;
      throw new MachineInstructionsError('CONNECTION_FAILED', request.action === 'write' ?
        localized($r('app.string.settings_core_ssh_connection_interrupted_while_saving_reload_to_check_stat_187')) : localized($r('app.string.settings_core_ssh_read_failed_check_the_connection_and_retry_188')));
    } finally {
      stopCancelling?.(); if (timer !== -1) clearTimeout(timer); this.channels.delete(channel); channel.close();
    }
  }
}
