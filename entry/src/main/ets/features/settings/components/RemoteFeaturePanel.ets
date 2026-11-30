import { remoteAuthoredMessage } from '../../../core/agent/RemoteAgentMessages';
import { localized } from '../../../shared/i18n/Localization';
import { PluginService } from '../../../core/application/PluginService';
import { ApplicationIntegrations } from '../../../core/application/ApplicationIntegrations';
import { CuratedPluginBlocker, CuratedPluginState } from '../../../core/plugins/CuratedPluginModels';
import { TaskSession } from '../../../core/workspace/WorkbenchModels';
import { ComponentMetrics } from '../../../shared/model/ComponentMetrics';
import { FeatureSwitchRow } from './FeatureSwitchRow';
import { reportSettingsResult, settingsSaved, settingsNotSaved, withReadTimeout } from '../model/SettingsBackgroundWork';

class PluginReadFailure {
  id: string = '';
  message: string = '';
}
class PluginActionFailure extends PluginReadFailure {
  action: 'install' | 'configure' = 'install';
  enabled: boolean = false;
  noSandbox?: boolean;
}

/** Uses the selected device context; hidden panels never start remote reads. */
@Component
export struct RemoteFeaturePanel {
  @StorageProp('appLanguageRevision') private appLanguageRevision: number = 0;
  private localized(resource: Resource, ...args: Array<string | number>): string {
    this.appLanguageRevision;
    return localized(resource, ...args);
  }

  /** web-access or agent-browser. */
  @Prop @Watch('contextChanged') featureId: string = '';
  @Prop @Watch('contextChanged') targetId: string = '';
  @Prop @Watch('contextChanged') visible: boolean = true;
  onBusyChanged: (busy: boolean) => void = (_busy: boolean): void => {};
  @Prop tasks: TaskSession[] = [];
  onOpenTask: (target: string, sessionId: string) => void = (_target: string, _sessionId: string): void => {};
  private loadedTarget: string = '';
  @State private states: CuratedPluginState[] = [];
  @State private loading: boolean = false;
  @State private working: string = '';
  @State private readFailures: PluginReadFailure[] = [];
  @State private actionFailures: PluginActionFailure[] = [];
  /** The value the user just chose, shown until the change is saved or fails. */
  @State private requested: string = '';
  @StorageProp('appAccentColor') private accent: string = '#355ADB';
  private active: boolean = false;
  private generation: number = 0;
  private timer: number = -1;
  private stopWatching?: () => void;
  aboutToAppear(): void {
    this.active = true;
    this.stopWatching = PluginService.subscribe((snapshot): void => {
      const target = snapshot.targetId;
      const state = snapshot.curated;
      if (this.active && target === this.targetId && state) {
        this.states = this.states.filter((value: CuratedPluginState): boolean => value.id !== state.id).concat([state]);
        this.readFailures = this.readFailures.filter((value: PluginReadFailure): boolean => value.id !== state.id);
      }
    });
    this.contextChanged();
  }
  aboutToDisappear(): void {
    this.active = false; this.generation++;
    if (this.timer >= 0) clearTimeout(this.timer);
    this.timer = -1; this.stopWatching?.(); this.onBusyChanged(false);
  }
  private contextChanged(): void {
    if (!this.active) return;
    this.generation++;
    if (this.timer >= 0) clearTimeout(this.timer);
    this.timer = -1; this.loading = false;
    if (this.loadedTarget !== this.featureId + ':' + this.targetId) { this.loadedTarget = this.featureId + ':' + this.targetId; this.states = []; this.readFailures = []; this.actionFailures = []; }
    if (this.visible && this.targetId && this.featureId) this.refresh();
  }
  private state(id: string): CuratedPluginState | undefined { return this.states.find((state: CuratedPluginState): boolean => state.id === id); }
  private pending(state?: CuratedPluginState): boolean { return !!state && ['downloading', 'installing', 'verifying', 'waiting'].includes(state.state); }
  private readFailure(id: string): PluginReadFailure | undefined { return this.readFailures.find((value: PluginReadFailure): boolean => value.id === id); }
  private actionFailure(id: string): PluginActionFailure | undefined { return this.actionFailures.find((value: PluginActionFailure): boolean => value.id === id); }
  private errorMessage(id: string): string {
    this.appLanguageRevision;
    return remoteAuthoredMessage(this.readFailure(id)?.message || this.actionFailure(id)?.message || (this.pending(this.state(id)) ? '' : this.state(id)?.message ?? ''));
  }
  /** A background status read only blocks changes until the first state is known. */
  private canConfigure(id: string): boolean { return (!this.loading || !!this.state(id)) && !this.working && !this.readFailure(id) && !this.pending(this.state(id)); }
  private canRunAction(id: string): boolean {
    if (this.loading || this.working) return false;
    if (this.readFailure(id)) return true;
    if (this.pending(this.state(id))) return false;
    return this.actionFailure(id)?.action === 'configure' || !(id === 'agent-browser' && this.state(id)?.rootUser && !this.state(id)?.noSandbox);
  }
  private async runAction(id: string): Promise<void> {
    if (!this.canRunAction(id)) return;
    if (this.readFailure(id)) { await this.refresh(); return; }
    const failed = this.actionFailure(id);
    if (failed?.action === 'configure') await this.configure(id, failed.enabled, failed.noSandbox);
    else await this.install(id);
  }
  private async refresh(): Promise<void> {
    const target = this.targetId, generation = ++this.generation;
    if (!this.active || !this.visible || !target || !this.featureId) return;
    if (this.timer >= 0) clearTimeout(this.timer);
    this.timer = -1; this.loading = true;
    await Promise.all([this.featureId].map(async (id: string): Promise<void> => {
      const before = this.state(id);
      try {
        const state = (await withReadTimeout(PluginService.get(id, target))).curated;
        if (!state) throw new Error(this.localized($r('app.string.settings_feature_status_unavailable_try_again')));
        if (!this.active || !this.visible || target !== this.targetId || generation !== this.generation) return;
        // A newer service event owns the state if it arrived during this read.
        if (before === this.state(id)) this.states = this.states.filter((value: CuratedPluginState): boolean => value.id !== id).concat([state]);
        this.readFailures = this.readFailures.filter((value: PluginReadFailure): boolean => value.id !== id);
      } catch (error) {
        if (this.active && this.visible && target === this.targetId && generation === this.generation && before === this.state(id))
          this.readFailures = this.readFailures.filter((value: PluginReadFailure): boolean => value.id !== id)
            .concat([{ id, message: (error as Error).message || this.localized($r('app.string.settings_could_not_read_try_again_247')) }]);
      }
    }));
    if (!this.active || !this.visible || target !== this.targetId || generation !== this.generation) return;
    this.loading = false;
    if (this.states.some((state: CuratedPluginState): boolean => this.pending(state) && !this.readFailure(state.id)))
      this.timer = setTimeout((): void => { this.refresh(); }, 2000);
  }
  private async install(id: string): Promise<void> {
    const state = this.state(id); if (!this.visible || !this.targetId || !state || !this.canConfigure(id)) return;
    const target = this.targetId; this.working = id; this.onBusyChanged(true);
    this.actionFailures = this.actionFailures.filter((value: PluginActionFailure): boolean => value.id !== id);
    try {
      await ApplicationIntegrations.installPlugin(id, target, state.revision);
      if (!this.active) reportSettingsResult(settingsSaved(this.title(id)));
    }
    catch (error) {
      if (!this.active) reportSettingsResult(settingsNotSaved(this.title(id), remoteAuthoredMessage((error as Error).message)));
      if (this.active && target === this.targetId) this.actionFailures = this.actionFailures.concat([
        { id, message: (error as Error).message || this.localized($r('app.string.settings_installation_failed_try_again_410')), action: 'install', enabled: false }]);
    }
    finally { if (this.active) { this.working = ''; this.onBusyChanged(false); if (target === this.targetId) await this.refresh(); } }
  }
  private async configure(id: string, enabled: boolean, noSandbox?: boolean): Promise<void> {
    const state = this.state(id); if (!this.visible || !this.targetId || !state || !this.canConfigure(id)) return;
    const target = this.targetId; this.working = id; this.onBusyChanged(true); this.requested = enabled ? 'on' : 'off';
    this.actionFailures = this.actionFailures.filter((value: PluginActionFailure): boolean => value.id !== id);
    try {
      await ApplicationIntegrations.configurePlugin(id, target, { enabled, noSandbox }, state.revision);
      if (!this.active) reportSettingsResult(settingsSaved(this.title(id)));
    }
    catch (error) {
      if (!this.active) reportSettingsResult(settingsNotSaved(this.title(id), remoteAuthoredMessage((error as Error).message)));
      if (this.active && target === this.targetId) this.actionFailures = this.actionFailures.concat([
        { id, message: (error as Error).message || this.localized($r('app.string.settings_could_not_save_try_again_139')), action: 'configure', enabled, noSandbox }]);
    }
    finally { if (this.active) { this.working = ''; this.onBusyChanged(false); if (target === this.targetId) await this.refresh(); } this.requested = ''; }
  }
  /** The switch already shows on and off; only reads, installation and failures need a state. */
  private label(id: string): string {
    const state = this.state(id);
    if (this.readFailure(id)) return this.loading ? this.localized($r('app.string.settings_reading_233')) : this.localized($r('app.string.settings_could_not_read_232'));
    if (this.actionFailure(id)) return this.localized($r('app.string.settings_action_failed_411'));
    if (!state) return this.loading ? this.localized($r('app.string.settings_reading_233')) : this.targetId ? this.localized($r('app.string.settings_waiting_to_read_412')) : this.localized($r('app.string.settings_no_machine_selected_413'));
    if (state.state === 'waiting') return this.localized($r('app.string.settings_waiting_for_tasks_414'));
    if (state.state === 'downloading') return this.localized($r('app.string.settings_downloading_415'));
    if (state.state === 'verifying') return this.localized($r('app.string.settings_verifying_416'));
    if (this.pending(state)) return this.localized($r('app.string.settings_installing_417'));
    if (state.state === 'interrupted') return this.localized($r('app.string.settings_installation_interrupted_418'));
    if (state.message) return this.localized($r('app.string.settings_needs_attention_234'));
    return '';
  }
  private tone(id: string): string {
    const state = this.state(id);
    if (this.readFailure(id)) return this.loading ? 'neutral' : 'error';
    if (this.actionFailure(id)) return 'error';
    if (!state || this.pending(state)) return 'neutral';
    return state.state === 'interrupted' || state.message ? 'warning' : 'neutral';
  }
  private action(id: string): string {
    if (this.readFailure(id) || this.actionFailure(id)) return this.localized($r('app.string.settings_retry_186'));
    const state = this.state(id); if (!state || this.pending(state)) return '';
    return state.message || state.state === 'interrupted' ? this.localized($r('app.string.settings_retry_186')) : '';
  }
  /** Installation runs behind the switch: it stays on while the feature downloads and installs. */
  private switchOn(id: string): boolean {
    const state = this.state(id);
    if (this.requested) return this.requested === 'on';
    return !!state && !this.readFailure(id) && (state.installed ? state.enabled : this.pending(state) || this.working === id);
  }
  private canToggle(id: string): boolean {
    const state = this.state(id);
    return this.canConfigure(id) && !!state && (state.installed || !(id === 'agent-browser' && state.rootUser && !state.noSandbox));
  }
  /** The switch also reports value changes made by a status read; only a real change is saved. */
  private async toggle(id: string, value: boolean): Promise<void> {
    const state = this.state(id); if (!state || !this.canToggle(id) || value === this.switchOn(id)) return;
    if (state.installed) await this.configure(id, value);
    else if (value) await this.install(id);
  }
  private title(id: string): string {
    return id === 'web-access' ? this.localized($r('app.string.settings_web_access')) : this.localized($r('app.string.settings_agent_browser'));
  }
  private blockers(id: string): CuratedPluginBlocker[] { return this.state(id)?.blockingSessions ?? []; }
  private blockerTitle(blocker: CuratedPluginBlocker): string {
    return this.tasks.find((task: TaskSession): boolean => task.id === blocker.sessionId)?.title || blocker.title;
  }
  private openBlocker(sessionId: string): void {
    if (this.states.some((state: CuratedPluginState): boolean => state.blockingSessions?.some((blocker: CuratedPluginBlocker): boolean => blocker.sessionId === sessionId)))
      this.onOpenTask(this.targetId, sessionId);
  }
  @Builder private extras(id: string) {
    Column({ space: ComponentMetrics.spaceSm }) {
      ForEach(this.blockers(id), (blocker: CuratedPluginBlocker) => {
        Button({ type: ButtonType.Normal }) {
          Row({ space: ComponentMetrics.spaceSm }) {
            Text(this.blockerTitle(blocker)).fontSize(ComponentMetrics.typeCaption).lineHeight(ComponentMetrics.lineCaption)
              .fontColor($r('app.color.text_primary')).layoutWeight(1).maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
            Text(this.localized($r('app.string.settings_view_task_428'))).fontSize(ComponentMetrics.typeCaption).fontColor(this.accent)
          }.width('100%')
        }.id('curated-blocker-' + id + '-' + blocker.sessionId).width('100%').constraintSize({ minHeight: ComponentMetrics.touchSize })
          .backgroundColor(Color.Transparent).accessibilityText(this.localized($r('app.string.settings_view_feature_blocker'), this.title(id), this.blockerTitle(blocker)))
          .onClick((): void => { this.openBlocker(blocker.sessionId); })
      }, (blocker: CuratedPluginBlocker): string => blocker.sessionId)
      if (id === 'agent-browser' && this.state(id)?.rootUser) {
        Row({ space: ComponentMetrics.spaceSm }) {
          Checkbox({ name: 'no-sandbox' }).id('curated-browser-no-sandbox').select(this.state(id)?.noSandbox ?? false)
            .width(ComponentMetrics.touchSize).height(ComponentMetrics.touchSize).enabled(this.canConfigure(id))
            .accessibilityText(this.localized($r('app.string.settings_allow_root_to_run_the_browser_without_the_chrome_sandbox_431')))
            .onChange((value: boolean): void => { if (value !== (this.state(id)?.noSandbox ?? false)) this.configure(id, this.state(id)?.enabled ?? false, value); })
          Text(this.localized($r('app.string.settings_this_connection_uses_root_and_requires_permission_to_run_without__432')))
            .fontSize(ComponentMetrics.typeCaption).lineHeight(ComponentMetrics.lineCaption).fontColor($r('app.color.text_secondary')).layoutWeight(1)
        }.width('100%')
      }
    }.width('100%').alignItems(HorizontalAlign.Start)
  }
  @Builder private row(id: string) {
    FeatureSwitchRow({ rowId: 'curated-' + id, title: this.localized($r('app.string.settings_enable')),
      accessibleName: this.localized($r('app.string.settings_enable_feature_named'), this.title(id)),
      description: id === 'web-access' ? this.localized($r('app.string.settings_search_the_web_and_extract_article_text_422')) : this.localized($r('app.string.settings_interact_with_web_pages_in_a_remote_browser_423')),
      details: id === 'web-access' ? this.localized($r('app.string.settings_web_access_attribution')) : this.localized($r('app.string.settings_agent_browser_attribution')),
      status: this.label(id), tone: this.tone(id), progress: this.pending(this.state(id)) ? remoteAuthoredMessage(this.state(id)?.message ?? '') : '',
      switchOn: this.switchOn(id), pending: !this.state(id) && !this.readFailure(id), canToggle: this.canToggle(id), onToggle: (value: boolean): void => { this.toggle(id, value); },
      actionId: 'curated-retry-' + id, actionLabel: this.action(id), canAct: this.canRunAction(id),
      onAction: (): void => { this.runAction(id); }, error: this.errorMessage(id),
      extra: (): void => { this.extras(id); } })
  }
  build() {
    Column() {
      if (this.featureId) this.row(this.featureId)
    }.id('curated-plugins-panel').width('100%').alignItems(HorizontalAlign.Start)
  }
}
