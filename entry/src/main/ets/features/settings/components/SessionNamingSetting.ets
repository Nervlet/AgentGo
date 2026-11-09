import { localized } from '../../../shared/i18n/Localization';
import { ComponentMetrics as M } from '../../../shared/model/ComponentMetrics';
import { PluginService, PluginSnapshot, PluginOperationError } from '../../../core/application/PluginService';
import { FeatureSwitchRow } from './FeatureSwitchRow';
import { reportSettingsResult, settingsSaved, settingsNotSaved } from '../model/SettingsBackgroundWork';

/** App-wide session naming; Agent changes apply immediately and failures keep the saved switch. */
@Component
export struct SessionNamingSetting {
  @StorageProp('appLanguageRevision') private appLanguageRevision: number = 0;
  private localized(resource: Resource, ...args: Array<string | number>): string {
    this.appLanguageRevision;
    return localized(resource, ...args);
  }

  @State private namingEnabled: boolean = true;
  @State private revision: string = '0';
  @State private loaded: boolean = false;
  @State private busy: boolean = false;
  @State private error: string = '';
  /** The value the user just chose, shown until the change is saved or fails. */
  @State private requested: string = '';
  private active: boolean = false;
  private stopWatching?: () => void;

  aboutToAppear(): void {
    this.active = true;
    this.stopWatching = PluginService.subscribe((snapshot: PluginSnapshot): void => { this.observe(snapshot); });
    this.load();
  }
  aboutToDisappear(): void { this.active = false; this.stopWatching?.(); this.stopWatching = undefined; }
  private async load(): Promise<void> {
    this.error = '';
    try { this.observe(await PluginService.get('session-naming', 'local')); }
    catch (_) { if (this.active) this.error = this.localized($r('app.string.settings_automatic_naming_settings_are_unavailable_240')); }
  }
  private async change(value: boolean): Promise<void> {
    if (!this.loaded || this.busy || value === this.namingEnabled) return;
    this.busy = true; this.error = ''; this.requested = value ? 'on' : 'off';
    try {
      const result = await PluginService.setEnabled('session-naming', 'local', value, this.revision);
      if (this.active) this.observe(result.snapshot);
      else reportSettingsResult(settingsSaved(this.localized($r('app.string.settings_automatic_naming_268'))));
    } catch (error) {
      if (!this.active) reportSettingsResult(settingsNotSaved(this.localized($r('app.string.settings_automatic_naming_268')), (error as Error).message));
      else {
        if (error instanceof PluginOperationError && error.snapshot) this.observe(error.snapshot);
        this.error = (error as Error).message || this.localized($r('app.string.settings_could_not_save_try_again_139'));
      }
    }
    finally { this.requested = ''; if (this.active) this.busy = false; }
  }
  private observe(snapshot: PluginSnapshot): void {
    if (!this.active || snapshot.pluginId !== 'session-naming') return;
    if (this.revision.length > snapshot.revision.length || (this.revision.length === snapshot.revision.length && this.revision > snapshot.revision)) return;
    this.namingEnabled = snapshot.config.enabled; this.revision = snapshot.revision; this.loaded = true;
  }

  build() {
    Column({ space: M.spaceSm }) {
      Text(this.localized($r('app.string.settings_sessions'))).fontSize(M.typeCaption).fontColor($r('app.color.text_secondary')).width('100%')
      FeatureSwitchRow({ rowId: 'session-naming', title: this.localized($r('app.string.settings_automatic_naming_268')),
        description: this.localized($r('app.string.settings_keep_manually_set_titles_269')),
        switchOn: this.requested ? this.requested === 'on' : this.loaded && this.namingEnabled, pending: !this.loaded && !this.error, canToggle: this.loaded && !this.busy,
        onToggle: (value: boolean): void => { this.change(value); }, error: this.error,
        actionId: 'session-naming-reload', actionLabel: this.error && !this.loaded ? this.localized($r('app.string.settings_reload_148')) : '',
        canAct: !this.busy, onAction: (): void => { this.load(); } })
    }.width('100%').alignItems(HorizontalAlign.Start).padding({ top: M.spaceMd })
  }
}
