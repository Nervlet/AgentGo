import { localized } from '../../../shared/i18n/Localization';
import { FeatureSwitchRow } from './FeatureSwitchRow';
import { PluginService, PluginSnapshot } from '../../../core/application/PluginService';
import { reportSettingsResult, settingsSaved, settingsNotSaved } from '../model/SettingsBackgroundWork';

@Component
export struct LocalLinuxFeature {
  @StorageProp('appLanguageRevision') private appLanguageRevision: number = 0;
  private localized(resource: Resource, ...args: Array<string | number>): string {
    this.appLanguageRevision;
    return localized(resource, ...args);
  }

  onBusyChanged: (busy: boolean) => void = (_busy: boolean): void => {};
  @State private snapshot: PluginSnapshot | undefined = undefined;
  @State private busy: boolean = false;
  @State private error: string = '';
  /** The value the user just chose, shown until the change is saved or fails. */
  @State private requested: string = '';
  private active: boolean = false;
  private unsubscribe?: () => void;
  aboutToAppear(): void {
    this.active = true;
    this.unsubscribe = PluginService.subscribe((value: PluginSnapshot): void => {
      if (this.active && value.pluginId === 'local-linux') this.snapshot = value;
    });
    this.load();
  }
  aboutToDisappear(): void { this.active = false; this.unsubscribe?.(); this.unsubscribe = undefined; this.onBusyChanged(false); }
  private async load(): Promise<void> {
    try { const value = await PluginService.get('local-linux', 'local'); if (this.active) { this.snapshot = value; this.error = ''; } }
    catch (error) { if (this.active) this.error = (error as Error).message; }
  }
  /** Turning the switch on also starts the first download, so the environment is ready when a task needs it. */
  private async toggle(enabled: boolean): Promise<void> {
    if (!this.snapshot || this.busy || enabled === this.snapshot.config.enabled) return;
    this.busy = true; this.onBusyChanged(true); this.error = ''; this.requested = enabled ? 'on' : 'off';
    try {
      const result = await PluginService.setEnabled('local-linux', 'local', enabled, this.snapshot.revision);
      if (enabled && !result.snapshot.linux?.installed && result.snapshot.linux?.state !== 'preparing')
        await PluginService.install('local-linux', 'local', result.snapshot.revision);
      if (!this.active) reportSettingsResult(settingsSaved(this.localized($r('app.string.settings_on_device_linux_264'))));
      else await this.load();
    }
    catch (error) {
      if (this.active) this.error = (error as Error).message;
      else reportSettingsResult(settingsNotSaved(this.localized($r('app.string.settings_on_device_linux_264')), (error as Error).message));
    }
    finally { this.requested = ''; if (this.active) { this.busy = false; this.onBusyChanged(false); } }
  }
  private async retry(): Promise<void> {
    if (!this.snapshot) { await this.load(); return; }
    this.busy = true; this.onBusyChanged(true); this.error = '';
    try { await PluginService.install('local-linux', 'local', this.snapshot.revision); await this.load(); }
    catch (error) { if (this.active) this.error = (error as Error).message; }
    finally { if (this.active) { this.busy = false; this.onBusyChanged(false); } }
  }
  /** The switch already shows on and off; only preparation, activity and failures need a state. */
  private status(): string {
    if (this.error) return this.snapshot ? this.localized($r('app.string.settings_action_failed_411')) : this.localized($r('app.string.settings_could_not_read_232'));
    if (!this.snapshot) return this.localized($r('app.string.settings_reading_233'));
    if (!this.snapshot.config.enabled) return '';
    if (this.snapshot.linux?.state === 'paused') return this.localized($r('app.string.settings_paused_505'));
    if (this.snapshot.linux?.state === 'preparing') return this.localized($r('app.string.settings_preparing_506'));
    if (this.snapshot.linux?.state === 'error') return this.localized($r('app.string.settings_preparation_failed_507'));
    if ((this.snapshot.linux?.activeJobs ?? 0) > 0) return this.localized($r('app.string.settings_commands_running_508'));
    return this.snapshot.linux?.state === 'ready' ? this.localized($r('app.string.settings_ready_509')) : '';
  }
  private tone(): string {
    if (this.error || this.snapshot?.linux?.state === 'error') return 'error';
    const linux = this.snapshot?.linux;
    return linux?.state === 'ready' || (linux?.activeJobs ?? 0) > 0 ? 'positive' : 'neutral';
  }
  private actionLabel(): string {
    return (!this.snapshot && this.error) || (this.snapshot?.config.enabled && this.snapshot.linux?.state === 'error') ? this.localized($r('app.string.settings_retry_186')) : '';
  }
  build() {
    FeatureSwitchRow({ rowId: 'local-linux', title: this.localized($r('app.string.settings_enable')),
      accessibleName: this.localized($r('app.string.settings_enable_feature_named'), this.localized($r('app.string.settings_on_device_linux_264'))),
      description: this.localized($r('app.string.settings_local_linux_description')),
      details: this.localized($r('app.string.settings_the_base_environment_is_about_62_mb_git_python_and_node_are_insta_514')),
      switchOn: this.requested ? this.requested === 'on' : this.snapshot?.config.enabled ?? false, pending: !this.snapshot && !this.error, canToggle: !!this.snapshot && !this.busy,
      onToggle: (enabled: boolean): void => { this.toggle(enabled); },
      status: this.status(), tone: this.tone(),
      error: this.error || (this.snapshot?.linux?.state === 'error' ? this.snapshot.linux.message : ''),
      progress: this.snapshot?.linux?.state === 'preparing' ? this.snapshot.linux.message : '',
      actionId: 'local-linux-retry', actionLabel: this.actionLabel(), canAct: !this.busy,
      onAction: (): void => { this.retry(); } })
  }
}
