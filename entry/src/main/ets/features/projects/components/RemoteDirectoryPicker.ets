import { ComponentMetrics } from '../../../shared/model/ComponentMetrics';
import { localized } from '../../../shared/i18n/Localization';
import { common } from '@kit.AbilityKit';
import { HostProfile } from '../../../core/ssh/HostProfile';
import { SshConnectionState } from '../../../core/ssh/SshConnectionState';
import { CredentialInfo } from '../../../core/credentials/Credential';
import { CredentialRuntime } from '../../../core/credentials/CredentialRuntime';
import { SshConnectionPane } from '../../connections/components/SshConnectionPane';
import { WorkbenchIcon } from '../../../shared/components/WorkbenchIcon';
import { WorkspaceRuntime, WorkspaceHandle } from '../../workspace/service/WorkspaceRuntime';
import { WorkspaceService } from '../../workspace/service/WorkspaceService';
import { RemoteEntry, displayPath } from '../../workspace/model/WorkspaceModels';
import { DirectoryPickerState, DirectoryPickerSnapshot, emptyDirectoryPicker, selectableDirectory, directoryParent } from '../model/DirectoryPickerState';

@Component
export struct RemoteDirectoryPicker {
  @StorageProp('appLanguageRevision') private appLanguageRevision: number = 0;
  private localized(resource: Resource, ...args: Array<string | number>): string {
    this.appLanguageRevision;
    return localized(resource, ...args);
  }

  @Prop @Watch('attach') host: HostProfile;
  @Prop initialDirectory: string = '~';
  @StorageProp('workbenchForeground') @Watch('foregroundChanged') private foreground: boolean = true;
  onSelection: (path: string) => void = (_path: string): void => {};
  @State private view: DirectoryPickerSnapshot = emptyDirectoryPicker();
  @State private connection: SshConnectionState = { phase: 'idle', message: '', fingerprint: '', previousFingerprint: '', keyType: '', generation: 0 };
  @State private credentials: CredentialInfo[] = [];
  @State private widthValue: number = 320;
  @State private query: string = '';
  @State private hidden: boolean = false;
  @State private attachError: string = '';
  private handle?: WorkspaceHandle;
  private controller?: DirectoryPickerState;
  private detachConnection?: () => void;
  private attachedKey: string = '';
  private scroller: Scroller = new Scroller();
  aboutToAppear(): void { this.attach(); }
  aboutToDisappear(): void { this.attachedKey = ''; this.controller?.cancel(); this.detachConnection?.(); }
  private attach(): void {
    const key = WorkspaceRuntime.hostKey(this.host);
    if (key === this.attachedKey) return;
    this.controller?.cancel(); this.detachConnection?.(); this.attachedKey = key;
    this.query = ''; this.attachError = ''; this.onSelection('');
    try {
      const handle = WorkspaceRuntime.open(this.getUIContext().getHostContext() as common.UIAbilityContext, this.host, 'directory-picker', '/');
      this.handle = handle;
      this.controller = new DirectoryPickerState(new WorkspaceService(handle.connection, '/'), (view: DirectoryPickerSnapshot) => {
        if (this.attachedKey !== key) return;
        this.view = view; this.onSelection(selectableDirectory(view) ? view.path : '');
      });
      this.detachConnection = handle.connection.subscribe((state: SshConnectionState) => {
        if (this.attachedKey !== key) return;
        this.connection = state;
        if (state.requiresInteraction) this.loadCredentials(key);
      });
      this.open(this.initialDirectory || '~');
    } catch (error) { this.attachError = (error as Error).message; }
  }
  private async loadCredentials(key: string): Promise<void> {
    try { const credentials = await CredentialRuntime.vault().list(); if (this.attachedKey === key) this.credentials = credentials; }
    catch (_) { if (this.attachedKey === key) this.credentials = []; }
  }
  private foregroundChanged(): void { if (this.foreground && this.attachedKey) this.controller?.open(); }
  private open(path: string): void { this.query = ''; this.scroller.scrollTo({ xOffset: 0, yOffset: 0 }); this.controller?.open(path); }
  private path(): string { return this.view.path || this.view.requestedPath; }
  private wide(): boolean { return this.widthValue >= 580; }
  private entries(): RemoteEntry[] {
    return this.view.entries.filter((entry: RemoteEntry) => (this.hidden || !entry.name.startsWith('.')) && entry.name.toLowerCase().includes(this.query.toLowerCase()));
  }
  @Builder private shortcut(label: string, icon: string, path: string) {
    Button({ type: ButtonType.Normal }) {
      Row({ space: 7 }) { WorkbenchIcon({ name: icon, iconSize: 17 }); Text(label).fontSize(12).fontColor($r('app.color.text_primary')) }
    }.id('directory-shortcut-' + icon).height(44).padding({ left: 10, right: 10 }).borderRadius(6)
      .backgroundColor(Color.Transparent).onClick(() => this.open(path))
  }
  @Builder private folders() {
    Column() {
      Row() {
        Button({ type: ButtonType.Normal }) { WorkbenchIcon({ name: 'chevron-left', iconSize: 18 }) }
          .id('directory-parent').width(44).height(44).padding(0).backgroundColor(Color.Transparent).accessibilityText(this.localized($r('app.string.chat_parent_directory')))
          .enabled(directoryParent(this.path()) !== this.path()).onClick(() => this.open(directoryParent(this.path())))
        Text(displayPath(this.path())).id('directory-current-path').fontSize(12).fontColor($r('app.color.text_primary')).layoutWeight(1)
          .maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis }).wordBreak(WordBreak.BREAK_ALL)
        Button({ type: ButtonType.Normal }) { WorkbenchIcon({ name: 'refresh', iconSize: 16 }) }
          .id('directory-refresh').width(44).height(44).padding(0).backgroundColor(Color.Transparent).accessibilityText(this.localized($r('app.string.chat_refresh_directory')))
          .enabled(!this.view.loading).onClick(() => this.controller?.open())
      }.width('100%').height(44)
      Row() { this.shortcut(this.localized($r('app.string.chat_home_directory')), 'home', '~'); this.shortcut(this.localized($r('app.string.chat_root_directory')), 'folder', '/') }
        .width('100%').visibility(this.wide() ? Visibility.None : Visibility.Visible)
      Row({ space: 4 }) {
        TextInput({ text: this.query, placeholder: this.localized($r('app.string.chat_filter_folders')) }).id('directory-filter').height(36).fontSize(12).layoutWeight(1)
          .backgroundColor($r('app.color.raised_background')).fontColor($r('app.color.text_primary')).borderRadius(6)
          .onChange((value: string) => { this.query = value; })
        Button(this.hidden ? this.localized($r('app.string.chat_all')) : this.localized($r('app.string.chat_general')), { type: ButtonType.Normal }).id('directory-hidden').width(48).height(44).fontSize(ComponentMetrics.typeCaption)
          .backgroundColor(Color.Transparent).fontColor($r('app.color.text_secondary')).accessibilityText(this.hidden ? this.localized($r('app.string.chat_hide_dot_folders')) : this.localized($r('app.string.chat_show_hidden_folders')))
          .onClick(() => { this.hidden = !this.hidden; })
      }.width('100%').height(44).padding({ left: 6 })
      List({ scroller: this.scroller, space: 0 }) {
        if (this.view.loading || this.view.error || this.entries().length === 0) {
          ListItem() {
            Column({ space: 6 }) {
              if (this.view.loading) LoadingProgress().width(24).height(24)
              Text(this.view.loading ? this.localized($r('app.string.chat_loading_remote_directory')) : this.view.error || (this.view.entries.length ? this.localized($r('app.string.chat_no_matching_folders')) : this.localized($r('app.string.chat_no_subfolders_you_can_use_this_directory'))))
                .fontSize(12).fontColor($r('app.color.text_secondary')).width('100%').wordBreak(WordBreak.BREAK_ALL)
              if (this.view.error) Button(this.localized($r('app.string.chat_reload')), { type: ButtonType.Normal }).height(44).fontSize(12)
                .backgroundColor($r('app.color.raised_background')).fontColor($r('app.color.text_primary')).onClick(() => this.controller?.open())
            }.width('100%').padding(12)
          }
        }
        if (!this.view.loading && !this.view.error) {
          ForEach(this.entries(), (entry: RemoteEntry) => {
            ListItem() {
              Button({ type: ButtonType.Normal }) {
                Row({ space: 8 }) {
                  WorkbenchIcon({ name: 'folder', iconSize: 18 })
                  Text(displayPath(entry.name)).fontSize(13).fontColor($r('app.color.text_primary')).layoutWeight(1)
                    .maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
                  WorkbenchIcon({ name: 'chevron-right', iconSize: 14 })
                }.width('100%')
              }.id('directory-entry-' + entry.path).width('100%').constraintSize({ minHeight: 44 }).borderRadius(0)
                .padding({ left: 10, right: 10, top: 6, bottom: 6 }).backgroundColor(Color.Transparent).onClick(() => this.open(entry.path))
            }
          }, (entry: RemoteEntry) => entry.path)
          if (this.view.more) ListItem() {
            Button(this.view.entries.length >= 10000 ? this.localized($r('app.string.chat_too_many_folders_open_a_subfolder_to_continue')) : this.localized($r('app.string.chat_load_more_folders')), { type: ButtonType.Normal }).height(44).width('100%').fontSize(12)
              .backgroundColor(Color.Transparent).fontColor($r('app.color.text_secondary')).enabled(this.view.entries.length < 10000)
              .onClick(() => this.controller?.open(this.view.requestedPath, true))
          }
        }
      }.width('100%').layoutWeight(1).scrollBar(BarState.Auto).scrollBarWidth(2).edgeEffect(EdgeEffect.None)
    }.width('100%').height('100%')
  }
  build() {
    Column() {
      if (this.attachError) Text(this.attachError).fontSize(13).fontColor($r('app.color.error_color')).padding(12)
      else if (this.connection.requiresInteraction) {
        SshConnectionPane({ host: this.host, state: this.connection, credentials: this.credentials, allowCredentialManagement: false,
          selectedCredentialId: this.connection.credentialId || '', credentialBusy: this.connection.credentialBusy || false,
          authActionLabel: this.localized($r('app.string.chat_authenticate_and_browse')), onConnect: () => this.controller?.open(), onCancel: () => this.handle?.connection.close(),
          onTrust: () => { this.handle?.connection.trust?.(); },
          onAuthenticate: (kind: string, secret: string, passphrase: string) => this.handle?.connection.authenticate?.(kind, secret, passphrase),
          onSelectCredential: (credential: CredentialInfo) => this.handle?.connection.selectCredential?.(credential.id, credential.kind),
          onUseSaved: () => { this.handle?.connection.useSaved?.(); } })
      } else {
        Row() {
          Column({ space: 2 }) {
            Text(this.host.name).fontSize(12).fontColor($r('app.color.text_secondary')).width('100%').padding({ left: 10, top: 12, bottom: 8 })
              .maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
            this.shortcut(this.localized($r('app.string.chat_home_directory')), 'home', '~')
            this.shortcut(this.localized($r('app.string.chat_root_directory')), 'folder', '/')
          }.width(this.wide() ? 132 : 0).height('100%').alignItems(HorizontalAlign.Start)
            .visibility(this.wide() ? Visibility.Visible : Visibility.None).clip(true)
            .border({ width: { right: 0.5 }, color: $r('app.color.divider_color') })
          Column() { this.folders() }.layoutWeight(1).height('100%')
        }.width('100%').height('100%')
      }
    }.id('remote-directory-picker').width('100%').height('100%')
      .onSizeChange((_old: SizeOptions, size: SizeOptions) => { const width = Number(size.width); if (width > 0) this.widthValue = width; })
  }
}
