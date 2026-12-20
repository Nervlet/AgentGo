import { ComponentMetrics as M } from '../../../shared/model/ComponentMetrics';
import { LengthMetrics } from '@kit.ArkUI';
import { localized } from '../../../shared/i18n/Localization';
import { FormAction } from '../../../shared/components/FormAction';
import { FormFeedback } from '../../../shared/components/FormFeedback';
import { PageHeader } from '../../../shared/components/PageHeader';
import { CloudSyncRuntime } from '../../../core/sync/CloudSyncRuntime';
import { SyncPhase, SyncStatus } from '../../../core/sync/SyncModels';
import { SyncConflictView, SyncVersionView, syncConflictViews, syncPhaseLabel, syncDeviceLabel } from '../model/SyncPresentation';
import { FeatureSwitchRow } from './FeatureSwitchRow';

@Component
export struct CloudSyncSettingsPage {
  @StorageProp('appLanguageRevision') @Watch('onLanguageChanged') private appLanguageRevision: number = 0;
  @Prop rootBackVisible: boolean = true;
  onClose: () => void = (): void => {};
  @State private syncEnabled: boolean = false;
  @State private secrets: boolean = false;
  @State private busy: boolean = false;
  @State private phase: SyncPhase = 'off';
  @State private lastSyncedAt: number = 0;
  @State private conflicts: SyncConflictView[] = [];
  private unsubscribe?: () => void;
  aboutToAppear(): void {
    const runtime = CloudSyncRuntime.current();
    this.accept(runtime.snapshot());
    this.unsubscribe = runtime.subscribe((status: SyncStatus): void => this.accept(status));
  }
  aboutToDisappear(): void { this.unsubscribe?.(); this.unsubscribe = undefined; }
  private onLanguageChanged(): void {
    this.conflicts = syncConflictViews(CloudSyncRuntime.current().snapshot().conflicts);
  }
  private accept(status: SyncStatus): void {
    this.syncEnabled = status.settings.enabled; this.secrets = status.settings.secrets;
    this.phase = status.phase; this.lastSyncedAt = status.settings.lastSyncedAt;
    this.conflicts = syncConflictViews(status.conflicts);
  }
  private text(resource: Resource, ...args: Array<string | number>): string {
    this.appLanguageRevision;
    return localized(resource, ...args);
  }
  private statusLabel(): string { this.appLanguageRevision; return syncPhaseLabel(this.phase); }
  private async action(operation: () => Promise<void>): Promise<void> {
    if (this.busy) return;
    this.busy = true;
    try { await operation(); } finally { this.busy = false; }
  }
  private versionLabel(version: SyncVersionView): string {
    this.appLanguageRevision;
    return this.text($r('app.string.sync_version_label'), syncDeviceLabel(version.device),
      new Date(version.modifiedAt).toLocaleString());
  }
  @Builder private conflict(conflict: SyncConflictView) {
    Column({ space: M.spaceSm }) {
      Text(conflict.label).fontSize(M.typeLabel).lineHeight(M.lineBody).fontWeight(FontWeight.Medium)
        .fontColor($r('app.color.text_primary')).width('100%')
      ForEach(conflict.versions, (version: SyncVersionView) => {
        Column({ space: M.spaceXs }) {
          Text(this.versionLabel(version)).fontSize(M.typeCaption).lineHeight(M.lineCaption)
            .fontColor($r('app.color.text_secondary')).width('100%')
          FormAction({ label: this.text(version.deleted ? $r('app.string.sync_choose_deletion') : $r('app.string.sync_choose_version')),
            available: !this.busy && this.phase !== 'syncing', onAction: (): void => {
              void this.action(() => CloudSyncRuntime.current().resolve(conflict.key, version.id,
                conflict.versions.map((item: SyncVersionView) => item.id)));
            } })
        }.width('100%').alignItems(HorizontalAlign.Start)
      }, (version: SyncVersionView): string => version.id)
    }.id('sync-conflict-' + conflict.key).width('100%').alignItems(HorizontalAlign.Start)
      .padding(M.spaceMd).backgroundColor($r('app.color.component_inset')).borderRadius(M.controlRadius)
  }
  @Builder private content() {
      Column({ space: M.spaceMd }) {
        FeatureSwitchRow({ rowId: 'cloud-sync-enabled', title: this.text($r('app.string.sync_switch')),
          icon: 'cloud', description: this.text($r('app.string.sync_description')),
          switchOn: this.syncEnabled, canToggle: !this.busy && this.phase !== 'syncing',
          onToggle: (value: boolean): void => {
            this.syncEnabled = value; void this.action(() => CloudSyncRuntime.current().enable(value));
          } })
        if (this.syncEnabled) {
          Divider().strokeWidth(0.5).color($r('app.color.settings_divider'))
          FeatureSwitchRow({ rowId: 'cloud-sync-secrets', title: this.text($r('app.string.sync_secrets')),
            icon: 'key', description: this.text($r('app.string.sync_secrets_description')),
            switchOn: this.secrets, canToggle: !this.busy && this.phase !== 'syncing',
            onToggle: (value: boolean): void => {
              this.secrets = value; void this.action(() => CloudSyncRuntime.current().includeSecrets(value));
            } })
        }
        if (this.phase !== 'off') {
          FormFeedback({ message: this.statusLabel(), neutral: this.phase !== 'synced',
            error: ['space', 'account', 'error', 'unavailable'].includes(this.phase) })
          if (this.lastSyncedAt > 0) { Text(this.text($r('app.string.sync_last_synced'), new Date(this.lastSyncedAt).toLocaleString()))
            .fontSize(M.typeCaption).lineHeight(M.lineCaption).fontColor($r('app.color.text_secondary')).width('100%') }
          Flex({ wrap: FlexWrap.Wrap, space: { main: LengthMetrics.vp(M.spaceSm), cross: LengthMetrics.vp(M.spaceSm) } }) {
            if (this.syncEnabled) { FormAction({ label: this.text($r('app.string.sync_now')),
              busy: this.busy || this.phase === 'syncing', onAction: (): void => {
                void this.action(() => CloudSyncRuntime.current().synchronize());
              } }) }
            FormAction({ label: this.text($r('app.string.sync_manage_cloud')), quiet: true,
              onAction: (): void => { void CloudSyncRuntime.current().openCloudSettings(); } })
          }.width('100%')
        }
        if (this.syncEnabled) { ForEach(this.conflicts, (conflict: SyncConflictView) => { this.conflict(conflict) },
          (conflict: SyncConflictView): string => conflict.key) }
      }.id('cloud-sync-settings').width('100%').alignItems(HorizontalAlign.Start)
        .padding({ left: M.spaceLg, right: M.spaceLg, bottom: this.phase !== 'off' ? M.spaceMd : 0 })
        .backgroundColor($r('app.color.settings_group')).borderRadius(M.surfaceRadius)
        .border({ width: 0.5, color: $r('app.color.settings_divider') })
  }
  build() {
    Column() {
      PageHeader({ settingsStyle: true,
        title: this.text($r('app.string.sync_title')), level: 2, backVisible: this.rootBackVisible,
        backLabel: this.text($r('app.string.settings_settings_184')), onBack: this.onClose }).margin({ bottom: M.spaceLg })
      Scroll() {
        Column() { this.content() }.width('100%')
          .padding({ left: M.pageInset, right: M.pageInset, bottom: M.spaceXl })
          .alignItems(HorizontalAlign.Start)
      }.width('100%').layoutWeight(1).align(Alignment.TopStart).scrollBar(BarState.Auto)
    }.id('settings-cloud-sync-page').width('100%').height('100%').backgroundColor($r('app.color.settings_background'))
  }
}
