import { localized } from '../../../shared/i18n/Localization';
import { ComponentMetrics } from '../../../shared/model/ComponentMetrics';
import { EditorStatus } from '../../../shared/model/EditorStatus';
import { HostProfile } from '../../../core/ssh/HostProfile';
import { SettingsDrafts } from '../../../core/storage/SettingsDrafts';
import { TaskSession } from '../../../core/workspace/WorkbenchModels';
import { PageHeader } from '../../../shared/components/PageHeader';
import { FormAction } from '../../../shared/components/FormAction';
import { SettingsDevicePicker } from './SettingsDevicePicker';
import { CuratedPluginsPanel } from './CuratedPluginsPanel';
import { LocalLinuxPlugin } from './LocalLinuxPlugin';

/** One built-in Agent feature: On-device Linux runs on this phone; Web Access and Browser Use run on an SSH device. */
@Component
export struct FeaturePage {
  @StorageProp('appLanguageRevision') private appLanguageRevision: number = 0;
  private localized(resource: Resource, ...args: Array<string | number>): string {
    this.appLanguageRevision;
    return localized(resource, ...args);
  }

  /** local-linux, web-access or browser-use. */
  @Prop feature: string = 'local-linux';
  @Prop @Watch('hostsChanged') hosts: HostProfile[] = [];
  @Prop tasks: TaskSession[] = [];
  @Prop rootBackVisible: boolean = true;
  @Prop @Watch('requestLeave') leaveRequest: number = 0;
  onAddHost: () => void = (): void => {};
  onOpenTask: (target: string, sessionId: string) => void = (_target: string, _sessionId: string): void => {};
  onClose: () => void = (): void => {};
  onEditorState: (state: EditorStatus) => void = (_state: EditorStatus): void => {};
  onLeaveAllowed: (id: number) => void = (_id: number): void => {};
  onLeaveCancelled: (id: number) => void = (_id: number): void => {};
  @State private targetId: string = '';
  @State private busy: boolean = false;

  aboutToAppear(): void {
    this.targetId = SettingsDrafts.get('features/target') ?? '';
    this.hostsChanged();
  }
  aboutToDisappear(): void { this.onEditorState({ dirty: false, busy: false }); }
  /** A pending change only keeps the device fixed; it continues after the page closes. */
  private busyChanged(value: boolean): void { this.busy = value; }
  private requestLeave(): void { this.onLeaveAllowed(this.leaveRequest); }
  private local(): boolean { return this.feature === 'local-linux'; }
  private availableHosts(): HostProfile[] { return this.hosts.filter((host: HostProfile) => host.removed !== true); }
  /** Keeps the remembered SSH device, or falls back to the first one. */
  private hostsChanged(): void {
    const hosts = this.availableHosts();
    if (!hosts.some((host: HostProfile): boolean => host.id === this.targetId)) this.targetId = hosts[0]?.id ?? '';
  }
  private targetOptions(): string[] { return this.availableHosts().map((host: HostProfile): string => host.name); }
  private targetIndex(): number { return Math.max(0, this.availableHosts().findIndex((host: HostProfile): boolean => host.id === this.targetId)); }
  private selectTarget(index: number): void {
    const id = this.availableHosts()[index]?.id;
    if (this.busy || !id || id === this.targetId) return;
    this.targetId = id; SettingsDrafts.put('features/target', id); SettingsDrafts.flush();
  }
  private title(): string {
    if (this.feature === 'web-access') return this.localized($r('app.string.settings_web_access'));
    if (this.feature === 'browser-use') return this.localized($r('app.string.settings_browser_use'));
    return this.localized($r('app.string.settings_on_device_linux_264'));
  }

  @Builder private curatedPanel(feature: string) {
    CuratedPluginsPanel({ featureId: feature, targetId: this.targetId, tasks: this.tasks,
      onBusyChanged: (value: boolean): void => { this.busyChanged(value); },
      onOpenTask: (target: string, sessionId: string): void => this.onOpenTask(target, sessionId) })
  }

  build() {
    Column() {
      PageHeader({ title: this.title(), level: 2, backVisible: this.rootBackVisible,
        backLabel: this.localized($r('app.string.settings_settings_184')), actionEnabled: !this.busy, onBack: this.onClose })
      if (!this.local() && this.targetId) {
        SettingsDevicePicker({ pickerId: 'feature-target', options: this.targetOptions(), selectedIndex: this.targetIndex(),
          includesThisDevice: false, available: !this.busy, onSelect: (index: number): void => { this.selectTarget(index); } })
      }
      Scroll() {
        Column() {
          if (this.local()) {
            LocalLinuxPlugin({ onBusyChanged: (value: boolean): void => { this.busyChanged(value); } })
          } else if (this.targetId && this.feature === 'web-access') {
            this.curatedPanel('web-access')
          } else if (this.targetId) {
            // A separate branch gives each feature its own panel instead of reusing the previous feature's rows.
            this.curatedPanel('browser-use')
          } else {
            Column({ space: ComponentMetrics.spaceMd }) {
              Text(this.localized($r('app.string.settings_feature_requires_ssh_connection'))).id('feature-requires-ssh')
                .fontSize(ComponentMetrics.typeBody).lineHeight(ComponentMetrics.lineBody).fontColor($r('app.color.text_secondary')).width('100%')
              FormAction({ actionId: 'feature-add-host', label: this.localized($r('app.string.settings_add_connection_605')), icon: 'plus',
                onAction: (): void => this.onAddHost() })
            }.width('100%').padding({ top: ComponentMetrics.spaceLg }).alignItems(HorizontalAlign.Start)
          }
        }.width('100%').padding({ left: ComponentMetrics.pageInset, right: ComponentMetrics.pageInset, bottom: ComponentMetrics.spaceXl })
          .alignItems(HorizontalAlign.Start)
      }.width('100%').layoutWeight(1).align(Alignment.TopStart).scrollBar(BarState.Auto)
    }.id('feature-page-' + this.feature).width('100%').height('100%').alignItems(HorizontalAlign.Start)
  }
}
