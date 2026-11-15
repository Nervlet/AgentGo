import { common, abilityAccessCtrl } from '@kit.AbilityKit';
import { BusinessError, distributedAccount, deviceInfo } from '@kit.BasicServicesKit';
import { util } from '@kit.ArkTS';
import { cryptoFramework } from '@kit.CryptoArchitectureKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { readSettingsFile, writeSettingsFile } from '../storage/SettingsFile';
import { ApplicationWorkbench } from '../application/ApplicationWorkbench';
import { CredentialRuntime } from '../credentials/CredentialRuntime';
import { CredentialSyncGuard } from '../credentials/Credential';
import { SyncChanges } from './SyncChanges';
import { SyncConflict, SyncPhase, SyncSettings, SyncStatus } from './SyncModels';
import { DeviceSyncRepository } from './DeviceSyncRepository';
import { DeviceSyncData } from './DeviceSyncData';
import { SyncEngine } from './SyncEngine';

export class CloudSyncRuntime {
  private static instance?: CloudSyncRuntime;
  static configure(context: common.UIAbilityContext, state: ApplicationWorkbench, hasFileEdits: (id: string) => boolean): void {
    if (!CloudSyncRuntime.instance) CloudSyncRuntime.instance = new CloudSyncRuntime(context, state, hasFileEdits);
  }
  static current(): CloudSyncRuntime {
    if (!CloudSyncRuntime.instance) throw new Error('SYNC_UNAVAILABLE');
    return CloudSyncRuntime.instance;
  }
  static foreground(active: boolean): void { CloudSyncRuntime.instance?.setForeground(active); }
  static dispose(): void { CloudSyncRuntime.instance?.close(); CloudSyncRuntime.instance = undefined; }
  private settings: SyncSettings;
  private status: SyncStatus;
  private repository: DeviceSyncRepository;
  private engine: SyncEngine;
  private data: DeviceSyncData;
  private listeners: Set<(status: SyncStatus) => void> = new Set<(status: SyncStatus) => void>();
  private timer: number = -1;
  private active: boolean = true;
  private running?: Promise<void>;
  private rerun: boolean = false;
  private requestedForce: boolean = false;
  private seenReady: boolean = false;
  private generation: number = 0;
  private syncGeneration: number = -1;
  private stopChanges: () => void;
  private stopPersistence: () => void;
  private path: string;
  private context: common.UIAbilityContext;
  private state: ApplicationWorkbench;
  constructor(context: common.UIAbilityContext, state: ApplicationWorkbench, hasFileEdits: (id: string) => boolean = (): boolean => false) {
    this.context = context; this.state = state;
    this.path = context.filesDir + '/cloud-sync-settings.json';
    this.settings = { enabled: false, secrets: false, owner: '', device: util.generateRandomUUID(true), lastSyncedAt: 0 };
    let damaged = false;
    try {
      const saved = readSettingsFile(this.path, 4096);
      if (saved) {
        const value = JSON.parse(saved) as SyncSettings;
        if (typeof value.enabled !== 'boolean' || typeof value.secrets !== 'boolean' ||
          typeof value.owner !== 'string' || !/^[a-zA-Z0-9-]{1,100}$/.test(value.device) ||
          !Number.isFinite(value.lastSyncedAt)) throw new Error('SYNC_INVALID');
        this.settings = value;
      }
    } catch (_) { damaged = true; }
    this.status = { phase: this.settings.enabled ? 'idle' : 'off', settings: this.settings, conflicts: [] };
    if (damaged) this.status.phase = 'error';
    this.repository = new DeviceSyncRepository(context, () => this.secretAccess() !== undefined);
    this.repository.onChange(() => this.schedule(true));
    this.data = new DeviceSyncData(state, () => this.secretAccess(), hasFileEdits);
    this.engine = new SyncEngine(this.repository, this.data,
      deviceInfo.deviceType + ':' + this.settings.device, () => util.generateRandomUUID(true));
    this.stopChanges = SyncChanges.subscribe(() => this.schedule(false));
    this.stopPersistence = state.subscribePersistence(() => {
      const first = !this.seenReady; this.seenReady = true;
      this.schedule(first);
    });
    if (state.isReady()) { this.seenReady = true; this.schedule(true); }
  }
  snapshot(): SyncStatus {
    return { phase: this.status.phase, settings: { enabled: this.settings.enabled, secrets: this.settings.secrets,
      owner: this.settings.owner, device: this.settings.device, lastSyncedAt: this.settings.lastSyncedAt },
      conflicts: this.status.conflicts.slice() };
  }
  subscribe(listener: (status: SyncStatus) => void): () => void {
    this.listeners.add(listener);
    return (): void => { this.listeners.delete(listener); };
  }
  private publish(phase: SyncPhase): void {
    this.status.phase = phase;
    this.listeners.forEach((listener) => { try { listener(this.snapshot()); } catch (_) {} });
  }
  private save(): void { writeSettingsFile(this.path, JSON.stringify(this.settings)); }
  private secretAccess(): CredentialSyncGuard | undefined {
    if (!this.active || !this.settings.enabled || !this.settings.secrets || this.syncGeneration !== this.generation) return undefined;
    const generation = this.generation;
    return (): void => {
      if (generation !== this.generation || this.syncGeneration !== generation ||
        !this.active || !this.settings.enabled || !this.settings.secrets)
        throw new Error('SYNC_CANCELLED');
    };
  }
  private async owner(): Promise<string> {
    const info = await distributedAccount.getDistributedAccountAbility().getOsAccountDistributedInfo();
    if (!info.id || info.id === '0' || info.event && info.event !== 'Ohos.account.event.LOGIN') throw new Error('SYNC_ACCOUNT');
    const digest = cryptoFramework.createMd('SHA256');
    await digest.update({ data: new util.TextEncoder().encodeInto(info.id) });
    return new util.Base64Helper().encodeToStringSync((await digest.digest()).data);
  }
  private async guard(generation: number): Promise<void> {
    if (generation !== this.generation || !this.settings.enabled || !this.active) throw new Error('SYNC_CANCELLED');
    if (await this.owner() !== this.settings.owner) throw new Error('SYNC_ACCOUNT');
    if (generation !== this.generation || !this.active) throw new Error('SYNC_CANCELLED');
  }
  async enable(enabled: boolean): Promise<void> {
    if (!enabled) {
      this.generation++;
      this.settings.enabled = false;
      this.requestedForce = false; this.rerun = false;
      if (this.timer !== -1) clearTimeout(this.timer);
      this.timer = -1;
      try { this.save(); this.publish('off'); } catch (error) { this.report(error as Error); }
      return;
    }
    const previous: SyncSettings = this.snapshot().settings;
    try {
      if (deviceInfo.sdkApiVersion < 23 || !canIUse('SystemCapability.DistributedDataManager.CloudSync.Client'))
        throw new Error('SYNC_UNAVAILABLE');
      const permission = await abilityAccessCtrl.createAtManager().requestPermissionsFromUser(this.context,
        ['ohos.permission.DISTRIBUTED_DATASYNC']);
      if (permission.authResults.some((result: number) => result !== 0)) throw new Error('SYNC_ACCOUNT');
      const owner = await this.owner();
      if (this.settings.owner && owner !== this.settings.owner) throw new Error('SYNC_ACCOUNT');
      this.settings.owner = owner; this.settings.enabled = true; this.save();
      await this.synchronize();
    } catch (error) { this.settings = previous; this.report(error as Error); }
  }
  async includeSecrets(value: boolean): Promise<void> {
    const previous = this.settings.secrets;
    const request = ++this.generation;
    try {
      if (value && !previous) await CredentialRuntime.vault().authorizeSync();
      if (request !== this.generation || !this.active) return;
      this.settings.secrets = value;
      try { this.save(); } catch (error) { this.settings.secrets = previous; throw error as Error; }
      if (this.settings.enabled) await this.synchronize();
      else this.publish('off');
    } catch (error) { if (request === this.generation) this.report(error as Error); }
  }
  private setForeground(active: boolean): void {
    this.active = active;
    if (!active) {
      this.generation++;
      if (this.timer !== -1) clearTimeout(this.timer);
      this.timer = -1;
    } else this.schedule(true);
  }
  private schedule(force: boolean): void {
    if (!this.active || !this.settings.enabled || !this.state.isReady()) return;
    this.requestedForce = this.requestedForce || force;
    if (this.running) { this.rerun = true; return; }
    if (this.timer !== -1) clearTimeout(this.timer);
    this.timer = setTimeout(() => {
      this.timer = -1;
      const requested = this.requestedForce; this.requestedForce = false;
      void this.run(requested);
    }, 1500);
  }
  synchronize(): Promise<void> { return this.run(true); }
  private run(force: boolean): Promise<void> {
    if (this.running) { this.rerun = true; this.requestedForce = this.requestedForce || force; return this.running; }
    if (!this.settings.enabled || !this.active || !this.state.isReady()) return Promise.resolve();
    const generation = this.generation;
    this.running = this.perform(generation, force).catch((error: Error) => this.report(error)).finally(() => {
      this.syncGeneration = -1;
      this.running = undefined;
      if (this.rerun) { this.rerun = false; this.schedule(false); }
    });
    return this.running;
  }
  private async prepare(generation: number): Promise<void> {
    await this.guard(generation);
    await this.repository.verifyOwner(this.settings.owner);
    await this.guard(generation);
    this.syncGeneration = generation;
  }
  private async perform(generation: number, force: boolean): Promise<void> {
    await this.prepare(generation);
    const changed = await this.engine.stage();
    if (!changed && !force && this.engine.pending === 0) return;
    this.publish('syncing');
    await this.guard(generation);
    await this.repository.synchronize();
    await this.guard(generation);
    this.data.waitingForCredentials = false;
    this.status.conflicts = await this.engine.merge();
    await this.guard(generation);
    this.settings.lastSyncedAt = Date.now(); this.save();
    this.publish(this.status.conflicts.length ? 'conflict' : this.data.waitingForCredentials ?
      'credentials' : this.engine.pending > 0 ? 'pending' : 'synced');
  }
  async resolve(key: string, revisionId: string, expectedIds: string[]): Promise<void> {
    if (this.running) { await this.running; return this.resolve(key, revisionId, expectedIds); }
    const generation = this.generation;
    this.running = this.performResolution(key, revisionId, expectedIds, generation)
      .catch((error: Error) => this.report(error)).finally(() => {
        this.syncGeneration = -1;
        this.running = undefined;
        if (this.rerun) { this.rerun = false; this.schedule(false); }
      });
    return this.running;
  }
  private async performResolution(key: string, revisionId: string, expectedIds: string[], generation: number): Promise<void> {
      await this.prepare(generation);
      const conflict = this.status.conflicts.find((conflict: SyncConflict) => conflict.key === key);
      if (!conflict) throw new Error('SYNC_CONFLICT_CHANGED');
      await this.engine.resolve(key, revisionId, expectedIds);
      await this.perform(generation, true);
  }
  private report(error: Error): void {
    const message = error.message;
    const code = (error as BusinessError).code;
    if (message === 'SYNC_CANCELLED') { this.publish(this.settings.enabled ? 'idle' : 'off'); return; }
    // Record only codes and app-owned error identifiers, never native messages or configuration values.
    const identifier = /^SYNC_[A-Z_0-9]+$/.test(message) ? message : 'NATIVE';
    hilog.warn(0xA601, 'AgentGoSync', 'Sync failed: %{public}s, code=%{public}d', identifier, Number.isFinite(code) ? code : 0);
    this.publish(message === 'SYNC_ACCOUNT' || code === 201 ? 'account' : message === 'SYNC_UNAVAILABLE' || code === 801 ? 'unavailable' :
      message === 'SYNC_CLOUD_6' ? 'space' : 'error');
  }
  async openCloudSettings(): Promise<void> {
    try { await this.context.startAbility({ uri: 'hicloud://cloudDrive/getInfo?path=MainActivity' }); }
    catch (_) { this.publish('error'); }
  }
  private close(): void {
    this.generation++;
    this.active = false;
    if (this.timer !== -1) clearTimeout(this.timer);
    this.stopChanges(); this.stopPersistence(); this.listeners.clear();
    void this.repository.close();
  }
}
