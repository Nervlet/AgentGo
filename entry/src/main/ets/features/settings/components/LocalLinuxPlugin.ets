import { localized } from '../../../shared/i18n/Localization';
import { BuiltinPluginDetail } from './BuiltinPluginDetail';
import { SettingsRow } from './SettingsRow';
import { PluginService, PluginSnapshot } from '../../../core/application/PluginService';

@Component
export struct LocalLinuxPlugin {
  @StorageProp('appLanguageRevision') private appLanguageRevision: number = 0;
  private localized(resource: Resource, ...args: Array<string | number>): string {
    this.appLanguageRevision;
    return localized(resource, ...args);
  }

  @Prop detailVisible: boolean = false;
  onOpen: () => void = (): void => {};
  onBusyChanged: (busy: boolean) => void = (_busy: boolean): void => {};
  @State private snapshot: PluginSnapshot | undefined = undefined;
  @State private busy: boolean = false;
  @State private error: string = '';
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
  private async toggle(enabled: boolean): Promise<void> {
    if (!this.snapshot || this.busy) return;
    this.busy = true; this.onBusyChanged(true); this.error = '';
    try { await PluginService.setEnabled('local-linux', 'local', enabled, this.snapshot.revision); await this.load(); }
    catch (error) { if (this.active) this.error = (error as Error).message; }
    finally { if (this.active) { this.busy = false; this.onBusyChanged(false); } }
  }
  private async prepare(): Promise<void> {
    if (!this.snapshot) { await this.load(); return; }
    this.busy = true; this.onBusyChanged(true); this.error = '';
    try { await PluginService.install('local-linux', 'local', this.snapshot.revision); await this.load(); }
    catch (error) { if (this.active) this.error = (error as Error).message; }
    finally { if (this.active) { this.busy = false; this.onBusyChanged(false); } }
  }
  private status(): string {
    if (this.error) return this.snapshot ? this.localized($r('app.string.settings_action_failed_411')) : this.localized($r('app.string.settings_could_not_read_232'));
    if (!this.snapshot) return this.localized($r('app.string.settings_reading_233'));
    if (!this.snapshot.config.enabled) return this.localized($r('app.string.settings_off_236'));
    if (this.snapshot.linux?.state === 'paused') return this.localized($r('app.string.settings_paused_505'));
    if (this.snapshot.linux?.state === 'preparing') return this.localized($r('app.string.settings_preparing_506'));
    if (this.snapshot.linux?.state === 'error') return this.localized($r('app.string.settings_preparation_failed_507'));
    if ((this.snapshot.linux?.activeJobs ?? 0) > 0) return this.localized($r('app.string.settings_commands_running_508'));
    if (this.snapshot.linux?.state === 'ready') return this.localized($r('app.string.settings_ready_509'));
    return this.snapshot.linux?.installed ? this.localized($r('app.string.settings_environment_installed_510')) : this.localized($r('app.string.settings_awaiting_download_511'));
  }
  private tone(): string {
    if (this.error || this.snapshot?.linux?.state === 'error') return 'error';
    if (!this.snapshot?.config.enabled) return 'neutral';
    const linux = this.snapshot.linux;
    return linux?.state === 'ready' || (linux?.activeJobs ?? 0) > 0 || (linux?.installed && linux?.state !== 'paused' && linux?.state !== 'preparing') ? 'positive' : 'neutral';
  }
  build() {
    Column() {
    if (!this.detailVisible) SettingsRow({ rowId: 'builtin-plugin-local-linux', icon: 'terminal', title: this.localized($r('app.string.settings_on_device_linux_264')),
      status: this.status(), tone: this.tone(), onOpen: this.onOpen })
    else BuiltinPluginDetail({ detailId: 'local-linux-detail', title: this.localized($r('app.string.settings_on_device_linux_264')),
      details: this.localized($r('app.string.settings_the_base_environment_is_about_62_mb_git_python_and_node_are_insta_514')),
      showSwitch: true, switchOn: this.snapshot?.config.enabled ?? true, canToggle: !!this.snapshot && !this.busy,
      toggleId: 'local-linux-enabled', toggleLabel: this.localized($r('app.string.settings_enable_on_device_linux_515')), onToggle: (enabled: boolean): void => { this.toggle(enabled); },
      status: this.status(), tone: this.tone(),
      error: this.error || (this.snapshot?.linux?.state === 'error' ? this.snapshot.linux.message : ''),
      actionId: 'local-linux-prepare', actionLabel: !this.snapshot && this.error ? this.localized($r('app.string.settings_retry_186')) : this.snapshot?.linux?.state === 'preparing' ||
        this.snapshot?.linux?.state === 'ready' ? '' : this.snapshot?.linux?.installed ? this.localized($r('app.string.settings_start_environment_516')) : this.localized($r('app.string.settings_prepare_environment_517')),
      progress: this.snapshot?.linux?.state === 'preparing' ? this.snapshot.linux.message : '',
      canAct: !this.busy && (this.snapshot ? this.snapshot.config.enabled && this.snapshot.linux?.state !== 'preparing' : !!this.error),
      onAction: (): void => { this.prepare(); } })
    }.width('100%')
  }
}
