import { localized } from '../../shared/i18n/Localization';
import { HostProfile, HostDraft, parseHostProfile } from '../ssh/HostProfile';
import { hostRemovalImpact, removeSavedHost, HostRemovalImpact } from '../ssh/HostRemoval';
import { PersistedWorkbench } from '../workspace/WorkbenchModels';
import { CredentialInfo } from '../credentials/Credential';
import { SetupDraft, prepareSetupHost } from '../workspace/Onboarding';
import { AuthenticationKind } from '../ssh/HostProfile';

export function hostRevision(host: HostProfile): string {
  const values: Array<string | number | boolean> = [host.id, host.name, host.hostname, host.port, host.username,
    host.authentication, host.credentialId ?? '', host.removed === true];
  if (host.localEnvironment) values.push(host.localEnvironment);
  return JSON.stringify(values);
}
export interface HostOperationContext {
  snapshot: () => PersistedWorkbench;
  commit: (base: PersistedWorkbench, next: PersistedWorkbench) => Promise<void>;
  ready: () => boolean;
  newId: () => string;
  credentials: () => Promise<CredentialInfo[]>;
  savePassword?: (name: string, password: string, deviceOnly: boolean) => Promise<CredentialInfo | undefined>;
  discardPassword?: (id: string) => Promise<void>;
  hasFileEdits: (id: string) => boolean;
  updated: (before: PersistedWorkbench, previous: HostProfile | undefined, host: HostProfile) => void;
  removed: (before: PersistedWorkbench, next: PersistedWorkbench, id: string) => Promise<void>;
}
export interface HostSaveResult { host: HostProfile; revision: string; needsCredential: boolean; }
export interface HostRemovalResult { removed: boolean; cleanupPending: boolean; }

/** Durable connection mutations are shared by the editor, onboarding and Agent. */
export class ApplicationHosts {
  private context: HostOperationContext;
  private queue: Promise<void> = Promise.resolve();
  constructor(context: HostOperationContext) { this.context = context; }
  private change<T>(action: () => Promise<T>): Promise<T> {
    const result = this.queue.then(action); this.queue = result.then((): void => {}, (): void => {}); return result;
  }
  private requireReady(): void { if (!this.context.ready()) throw new Error(localized($r('app.string.application_workbench_is_not_ready'))); }
  private check(host: HostProfile | undefined, expectedRevision?: string): void {
    if (expectedRevision !== undefined && expectedRevision !== (host ? hostRevision(host) : 'missing'))
      throw new Error(localized($r('app.string.application_connection_changed_elsewhere_read_it_again_and_merge_changes')));
  }
  impact(id: string): HostRemovalImpact { this.requireReady(); return hostRemovalImpact(this.context.snapshot(), id); }
  private async publish(before: PersistedWorkbench, previous: HostProfile | undefined, host: HostProfile,
    setupDraft?: SetupDraft): Promise<HostSaveResult> {
    if (host.authentication !== 'password' && host.authentication !== 'privateKey') throw new Error(localized($r('app.string.application_invalid_authentication_method')));
    if (host.localEnvironment === 'hishell') host.credentialId = undefined;
    if (host.credentialId) {
      const credential = (await this.context.credentials()).find((value: CredentialInfo) => value.id === host.credentialId);
      if (!credential || credential.kind !== host.authentication || (credential.deviceOnly && !host.localEnvironment)) throw new Error(localized($r('app.string.application_credential_does_not_exist_or_does_not_match_the_authentication_me')));
    }
    const addressChanged = previous && (previous.hostname !== host.hostname || previous.port !== host.port ||
      previous.username !== host.username || previous.authentication !== host.authentication || previous.credentialId !== host.credentialId);
    if (addressChanged && this.context.hasFileEdits(host.id)) throw new Error(localized($r('app.string.application_this_host_has_unsaved_files_or_saves_in_progress_save_or_discard_')));
    const next = this.context.snapshot();
    const latest = next.hosts.find((value: HostProfile) => value.id === host.id);
    if (previous && (!latest || hostRevision(latest) !== hostRevision(previous))) throw new Error(localized($r('app.string.application_connection_changed_elsewhere_read_it_again_and_merge_changes')));
    next.hosts = previous ? next.hosts.map((value: HostProfile) => value.id === host.id ? host : value) : next.hosts.concat([host]);
    if (setupDraft) next.setupDraft = setupDraft;
    await this.context.commit(this.context.snapshot(), next);
    this.context.updated(before, previous, host);
    return { host, revision: hostRevision(host), needsCredential: host.localEnvironment !== 'hishell' && !host.credentialId };
  }
  prepareSetup(draft: SetupDraft, credentialId?: string, authentication?: AuthenticationKind): Promise<HostSaveResult> {
    return this.change(async (): Promise<HostSaveResult> => {
      this.requireReady(); const before = this.context.snapshot();
      const prepared = prepareSetupHost(before, draft, credentialId, authentication);
      const host = prepared.hosts.find((value: HostProfile) => value.id === prepared.setupDraft?.hostId)!;
      return this.publish(before, before.hosts.find((value: HostProfile) => value.id === host.id), host, prepared.setupDraft);
    });
  }
  /** The optional password is native UI input, not part of HostDraft or the Agent tool schema. */
  save(draft: HostDraft, id?: string, expectedRevision?: string, password: string = ''): Promise<HostSaveResult> {
    return this.change(async (): Promise<HostSaveResult> => {
      this.requireReady();
      const before = this.context.snapshot();
      const previous = id ? before.hosts.find((host: HostProfile) => host.id === id) : undefined;
      if (id && (!previous || previous.removed)) throw new Error(localized($r('app.string.application_connection_no_longer_exists_read_it_again')));
      this.check(previous, expectedRevision);
      if (previous && draft.localEnvironment && draft.localEnvironment !== previous.localEnvironment)
        throw new Error(localized($r('app.string.settings_local_ssh_invalid_endpoint')));
      const input: HostDraft = { name: draft.name, hostname: draft.hostname, port: draft.port, username: draft.username,
        authentication: draft.authentication, credentialId: draft.credentialId, localEnvironment: previous?.localEnvironment ?? draft.localEnvironment };
      const host = parseHostProfile(input, id ?? this.context.newId());
      if (host.localEnvironment === 'hishell' && !previous &&
        before.hosts.some((other: HostProfile) => !other.removed && other.localEnvironment === 'hishell'))
        throw new Error(localized($r('app.string.settings_hishell_exists')));
      if (host.localEnvironment === 'linux' && before.hosts.some((other: HostProfile) =>
        other.id !== host.id && !other.removed && other.localEnvironment === 'linux' && other.port === host.port))
        throw new Error(localized($r('app.string.settings_local_ssh_port_used')));
      if (!password) return this.publish(before, previous, host);
      if (host.authentication !== 'password' || !this.context.savePassword)
        throw new Error(localized($r('app.string.application_invalid_authentication_method')));
      if (previous && this.context.hasFileEdits(host.id))
        throw new Error(localized($r('app.string.application_this_host_has_unsaved_files_or_saves_in_progress_save_or_discard_')));
      const credential = await this.context.savePassword(host.name.slice(0, 80), password, !!host.localEnvironment);
      password = '';
      if (!credential) throw new Error(localized($r('app.string.app_could_not_save_the_connection_try_again_83')));
      host.credentialId = credential.id;
      try { return await this.publish(before, previous, host); }
      catch (error) {
        // Roll back only this newly-created record; never overwrite or delete a reusable password.
        if (!this.context.snapshot().hosts.some((host: HostProfile) => host.credentialId === credential.id))
          await this.context.discardPassword?.(credential.id).catch(() => {});
        throw error as Error;
      }
    });
  }
  remove(id: string, expectedRevision?: string): Promise<HostRemovalResult> {
    return this.change(async (): Promise<HostRemovalResult> => {
      this.requireReady(); const before = this.context.snapshot();
      this.check(before.hosts.find((host: HostProfile) => host.id === id), expectedRevision);
      if (this.context.hasFileEdits(id)) throw new Error(localized($r('app.string.application_this_host_has_unsaved_files_or_saves_in_progress_save_or_discard_')));
      const next = removeSavedHost(before, id);
      if (next === before) return { removed: false, cleanupPending: false };
      await this.context.commit(before, next);
      try { await this.context.removed(before, this.context.snapshot(), id); }
      catch (_) { return { removed: true, cleanupPending: true }; }
      return { removed: true, cleanupPending: false };
    });
  }
  detachCredential(id: string): Promise<void> {
    return this.change(async (): Promise<void> => {
      this.requireReady(); const before = this.context.snapshot(); const next = this.context.snapshot();
      const changed = before.hosts.filter((host: HostProfile) => host.credentialId === id);
      if (changed.some((host: HostProfile) => this.context.hasFileEdits(host.id))) throw new Error(localized($r('app.string.application_hosts_using_this_credential_have_unsaved_files_save_or_discard_th')));
      next.hosts = before.hosts.map((host: HostProfile) => host.credentialId === id ?
        { id: host.id, name: host.name, hostname: host.hostname, username: host.username, port: host.port,
          authentication: host.authentication, removed: host.removed, localEnvironment: host.localEnvironment, credentialId: undefined } : host);
      await this.context.commit(before, next);
      changed.forEach((host: HostProfile): void => this.context.updated(before, host, next.hosts.find((value: HostProfile) => value.id === host.id)!));
    });
  }
}
