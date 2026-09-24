import { SafeAreaPaint } from '../../../shared/components/SafeAreaPaint';
import { webview } from '@kit.ArkWeb';
import { inputMethod } from '@kit.IMEKit';
import { common } from '@kit.AbilityKit';
import { HostProfile } from '../../../core/ssh/HostProfile';
import { CredentialInfo } from '../../../core/credentials/Credential';
import { TerminalPreferences, defaultTerminalPreferences, copyTerminalPreferences } from '../../../core/settings/TerminalPreferences';
import { TerminalBridge } from '../service/TerminalBridge';
import { TerminalViewStateStore } from '../service/TerminalViewStateStore';
import { validateTerminalLink, openTerminalLink, copyTerminalLink } from '../service/TerminalLinkService';
import { CredentialRuntime } from '../../../core/credentials/CredentialRuntime';
import { SshRuntime } from '../../../core/ssh/SshRuntime';
import { SshConnectionState } from '../../../core/ssh/SshConnectionState';
import { TerminalListener } from '../../../core/ssh/SshSessionManager';
import { SshConnectionPane } from '../../connections/components/SshConnectionPane';
import { WorkbenchIcon } from '../../../shared/components/WorkbenchIcon';
import { ActionLabel } from '../../../shared/components/ActionLabel';
import { TerminalActionsMenu } from './TerminalActionsMenu';

interface TerminalAppearanceResult {
  status: string;
  applied: boolean;
}

@Component
export struct TerminalPane {
  @Prop @Watch('onHostChanged') host: HostProfile;
  @Prop sessionId: string = '';
  @Prop directory: string = '';
  @Prop showStatusBar: boolean = true;
  @Prop @Watch('onVisibilityChanged') visibleInWorkspace: boolean = true;
  @Prop @Watch('onFocusRequestChanged') focusRequest: number = 0;
  onFocusHandled: (request: number) => void = (_request: number): void => {};
  @StorageProp('terminalPreferences') @Watch('syncAppearance')
  private appearance: TerminalPreferences = defaultTerminalPreferences();
  @State private appearanceNotice: string = '';
  @State private webPainted: boolean = false;
  @StorageProp('isDarkMode') @Watch('syncTheme') private dark: boolean = false;
  @State private state: SshConnectionState = { phase: 'idle', message: '尚未连接', fingerprint: '', previousFingerprint: '', keyType: '', generation: 0 };
  @State private credentials: CredentialInfo[] = [];
  @State private historyAvailable: boolean = false;
  @State private link: string = '';
  @State private notice: string = '';
  @State private linkBusy: boolean = false;
  onStateChanged: (id: string, state: SshConnectionState) => void = (_id: string, _state: SshConnectionState): void => {};
  onManageCredentials: (id: string, generation: number) => void = (_id: string, _generation: number): void => {};
  private controller: webview.WebviewController = new webview.WebviewController();
  private bridge: TerminalBridge = new TerminalBridge();
  private webReady: boolean = false;
  private active: boolean = false;
  private listener?: TerminalListener;
  private focusTimer: number = -1;
  private focusEpoch: number = 0;
  private focusInFlightEpoch: number = -1;
  private focusAttempts: number = 0;
  private handledFocusRequest: number = 0;
  private webFocused: boolean = false;

  aboutToAppear(): void {
    this.active = true;
    const manager = SshRuntime.manager();
    this.state = manager.state(this.sessionId);
    this.historyAvailable = manager.history(this.sessionId).length > 0;
    this.onStateChanged(this.sessionId, this.state);
    this.refreshCredentials();
    this.listener = (state: SshConnectionState, output: string): void => {
      const generationChanged = state.generation !== this.state.generation;
      const credentialsChanged = state.credentialId !== this.state.credentialId ||
        (state.phase === 'auth' && this.state.phase !== 'auth');
      this.state = state;
      this.onStateChanged(this.sessionId, state);
      if (credentialsChanged) this.refreshCredentials();
      if (generationChanged) {
        TerminalViewStateStore.remove(this.sessionId);
        if (this.webReady) this.javascript('window.terminalApi?.reset(' + state.generation + ')');
      }
      if (output) this.historyAvailable = true;
      if (generationChanged && this.host.removed && this.webReady) this.restoreHistory();
      if (output && this.webReady) this.write(output);
      this.scheduleTerminalFocus();
    };
    manager.subscribe(this.sessionId, this.listener);
    this.ensureConnection();
    this.bridge.setInputHandler((data: string) => { if (this.visibleInWorkspace && !this.host.removed) manager.write(this.sessionId, data); });
    this.bridge.setResizeHandler((columns: number, rows: number) => { if (this.visibleInWorkspace) manager.resize(this.sessionId, columns, rows); });
    this.bridge.setViewportHandler((value: string) => {
      TerminalViewStateStore.saveJson(this.sessionId, this.state.generation, value);
    });
    this.bridge.setLinkHandler((value: string) => { this.showLink(value); });
    this.bridge.setCopyLinkHandler((value: string) => { this.copyLink(value); });
    this.bridge.setTerminalAppearance(this.appearance);
    this.bridge.setAppearanceHandler((value: string) => {
      if (!this.active) return;
      try {
        const result = JSON.parse(value) as TerminalAppearanceResult;
        if (result.applied) this.appearanceNotice = result.status === 'fallback' ? '字体加载失败，暂时使用系统等宽字体。可在设置中重新选择。' : '';
      } catch (_) {}
    });
    this.bridge.setColorMode(this.dark ? 'dark' : 'light');
    this.bridge.setRenderedHandler((generation: number) => {
      if (this.active && generation === this.state.generation) {
        this.webPainted = true; this.scheduleTerminalFocus();
      }
    });
    this.bridge.setReadyHandler(() => {
      this.webReady = true; this.syncTheme(); this.syncAppearance();
      this.onVisibilityChanged();
      this.restoreHistory();
    });
  }

  aboutToDisappear(): void {
    this.active = false;
    this.finishFocusRequest();
    SshRuntime.manager().setViewVisible(this.sessionId, false);
    if (this.listener) SshRuntime.manager().unsubscribe(this.sessionId, this.listener);
    this.listener = undefined; this.webReady = false; this.webPainted = false;
    this.bridge.setRenderedHandler(() => {}); this.bridge.setAppearanceHandler(() => {});
    this.bridge.setInputHandler(() => {}); this.bridge.setResizeHandler(() => {}); this.bridge.setReadyHandler(() => {});
    this.bridge.setViewportHandler(() => {}); this.bridge.setLinkHandler(() => {}); this.bridge.setCopyLinkHandler(() => {});
  }

  private async refreshCredentials(): Promise<void> {
    try {
      const list = await CredentialRuntime.vault().list();
      if (this.active) this.credentials = list;
    } catch (_) { if (this.active) this.notice = '凭据列表暂时无法读取，可以重试或本次输入'; }
  }

  private ensureConnection(): void {
    if (!this.active) return;
    const manager = SshRuntime.manager();
    manager.setViewVisible(this.sessionId, this.visibleInWorkspace);
    if (this.visibleInWorkspace) manager.ensureConnected(this.sessionId, this.host, this.directory);
  }
  private onHostChanged(): void {
    this.ensureConnection();
    if (this.host.removed) this.finishFocusRequest();
    if (this.webReady) {
      this.javascript('window.terminalApi?.setReadOnly(' + (this.host.removed === true) + ')');
      if (this.host.removed) this.restoreHistory();
    }
  }
  private restoreHistory(): void {
    const saved = TerminalViewStateStore.get(this.sessionId, this.state.generation);
    const history = SshRuntime.manager().history(this.sessionId);
    this.historyAvailable = history.length > 0;
    this.javascript('window.terminalApi?.reset(' + this.state.generation + ')');
    this.javascript('window.terminalApi?.beginRestore(' + this.state.generation + ')');
    this.javascript('window.terminalApi?.setReadOnly(' + (this.host.removed === true) + ')');
    history.forEach((data: string) => this.write(data));
    this.javascript('window.terminalApi?.endRestore(' + JSON.stringify(saved ?? null) + ')');
  }

  private onVisibilityChanged(): void {
    this.ensureConnection();
    if (!this.visibleInWorkspace) {
      this.finishFocusRequest();
      if (this.webFocused) this.dismissKeyboard();
    }
    if (this.webReady) this.javascript('window.terminalApi?.setActive(' + this.visibleInWorkspace + ')');
    this.scheduleTerminalFocus();
  }

  private onFocusRequestChanged(): void {
    this.focusEpoch++; this.focusAttempts = 0;
    if (this.focusTimer !== -1) clearTimeout(this.focusTimer);
    this.focusTimer = -1; this.scheduleTerminalFocus();
  }

  private focusReady(request: number, epoch: number): boolean {
    return request > 0 && request === this.focusRequest && request !== this.handledFocusRequest && epoch === this.focusEpoch &&
      this.active && this.visibleInWorkspace && this.webReady && this.webPainted && this.state.phase === 'ready' &&
      !this.host.removed && !this.link;
  }

  private scheduleTerminalFocus(): void {
    if (this.focusTimer !== -1 || this.focusInFlightEpoch === this.focusEpoch || this.focusAttempts >= 3 ||
      !this.focusReady(this.focusRequest, this.focusEpoch)) return;
    const request = this.focusRequest; const epoch = this.focusEpoch;
    // Let ArkUI apply Web visibility before asking the native input client to attach.
    this.focusTimer = setTimeout((): void => {
      this.focusTimer = -1; this.focusTerminal(request, epoch);
    }, this.focusAttempts === 0 ? 0 : 80);
  }

  private async focusTerminal(request: number, epoch: number): Promise<void> {
    if (!this.focusReady(request, epoch)) return;
    this.focusInFlightEpoch = epoch;
    this.focusAttempts++;
    try {
      this.controller.requestFocus();
      const focused = await this.controller.runJavaScript('window.terminalApi?.focus() === true');
      if (!this.focusReady(request, epoch)) return;
      if (focused !== 'true') throw new Error('Terminal input is not ready');
      await inputMethod.getController().showTextInput();
      if (this.focusReady(request, epoch)) this.finishFocusRequest();
    } catch (_) {
      if (!this.focusReady(request, epoch)) return;
      if (this.focusAttempts >= 3) this.finishFocusRequest();
    } finally {
      if (this.focusInFlightEpoch === epoch) this.focusInFlightEpoch = -1;
      if (this.focusReady(request, epoch)) this.scheduleTerminalFocus();
    }
  }

  private finishFocusRequest(): void {
    this.focusEpoch++;
    if (this.focusTimer !== -1) clearTimeout(this.focusTimer);
    this.focusTimer = -1;
    if (this.focusRequest > 0 && this.handledFocusRequest !== this.focusRequest) {
      this.handledFocusRequest = this.focusRequest; this.onFocusHandled(this.focusRequest);
    }
  }
  private javascript(code: string): void { this.controller.runJavaScript(code).catch(() => {}); }
  private dismissKeyboard(): void {
    try {
      this.getUIContext().getFocusController().clearFocus();
      inputMethod.getController().stopInputSession().catch(() => {});
    } catch (_) {}
  }
  private syncAppearance(): void {
    this.bridge.setTerminalAppearance(this.appearance);
    if (this.webReady) this.javascript('window.terminalApi?.setAppearance(' + this.bridge.getTerminalAppearance() + ')');
  }
  private syncTheme(): void {
    this.bridge.setColorMode(this.dark ? 'dark' : 'light');
    if (this.webReady) this.javascript('window.terminalApi?.setColorMode(' + JSON.stringify(this.dark ? 'dark' : 'light') + ')');
  }
  private write(base64: string): void { this.javascript('window.terminalApi?.writeBase64(' + JSON.stringify(base64) + ')'); }
  private showLink(value: string): void {
    const link = validateTerminalLink(value);
    if (!link) { this.notice = '仅支持有效的 HTTP 或 HTTPS 链接'; return; }
    this.dismissKeyboard(); this.link = link; this.notice = '';
  }
  private async openLink(): Promise<void> {
    if (this.linkBusy) return;
    this.linkBusy = true; this.notice = '';
    try { await openTerminalLink(this.getUIContext().getHostContext() as common.UIAbilityContext, this.link); }
    catch (error) { if (this.active) this.notice = (error as Error).message; }
    finally { if (this.active) this.linkBusy = false; }
  }
  private async copyLink(value: string): Promise<void> {
    try { await copyTerminalLink(value); if (this.active) this.notice = '链接已复制'; }
    catch (error) { if (this.active) this.notice = (error as Error).message; }
  }

  @Builder private terminalMenu() {
    TerminalActionsMenu(this.sessionId, this.host.name, this.directory)
  }

  @Builder private linkActions() {
    Column({ space: 0 }) {
      Text(this.link).fontSize(12).fontColor($r('app.color.text_secondary')).maxLines(2).width('100%')
        .textOverflow({ overflow: TextOverflow.Ellipsis }).padding({ left: 8, right: 8, top: 6 })
      Row({ space: 4 }) {
        Button({ type: ButtonType.Normal }) {
          ActionLabel({ label: '打开链接', icon: 'link', textSize: 12 })
        }.id('terminal-link-open').height(44).layoutWeight(1)
          .fontSize(12).backgroundColor(Color.Transparent).fontColor($r('app.color.text_primary'))
          .enabled(!this.linkBusy).onClick(() => { this.openLink(); })
        Button({ type: ButtonType.Normal }) {
          ActionLabel({ label: '复制链接', icon: 'copy', textSize: 12 })
        }.id('terminal-link-copy').height(44).layoutWeight(1)
          .fontSize(12).backgroundColor(Color.Transparent).fontColor($r('app.color.text_primary'))
          .onClick(() => { this.copyLink(this.link); })
        Button({ type: ButtonType.Normal }) { WorkbenchIcon({ name: 'close', iconSize: 16 }) }
          .id('terminal-link-dismiss').height(44).width(44).padding(0).backgroundColor(Color.Transparent)
          .accessibilityText('收起链接操作').onClick(() => { this.link = ''; this.notice = ''; })
      }.width('100%')
    }.width('100%').backgroundColor($r('app.color.raised_background'))
  }

  build() {
    Stack() {
      SafeAreaPaint({ coverTop: false, paintColor: (this.state.phase === 'ready' || this.host.removed) ?
        (this.dark ? '#101114' : '#FFFFFF') : $r('app.color.panel_background') })
      Column() {
        if (!this.host.removed && this.state.phase === 'ready' && this.showStatusBar) {
          Text('已连接 · ' + this.host.name).id('ssh-connected').fontSize(11).fontColor($r('app.color.success_color'))
            .width('100%').height(24).padding({ left: 8 }).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
            .accessibilityText('已连接，长按打开终端快捷键')
            .bindContextMenu(this.terminalMenu, ResponseType.LongPress)
        }
        Stack() {
          Web({ src: $rawfile('terminal/index.html'), controller: this.controller }).id('ssh-terminal-web')
            .width('100%').height('100%').javaScriptAccess(true).domStorageAccess(false)
            .backgroundColor(this.dark ? '#101114' : '#FFFFFF').opacity(this.webPainted ? 1 : 0)
            .fileAccess(false).onlineImageAccess(false)
            .onFocus(() => { this.webFocused = true; })
            .onBlur(() => { this.webFocused = false; this.finishFocusRequest(); })
            .onOverrideUrlLoading(() => this.webReady)
            .onControllerAttached(() => {
              this.controller.registerJavaScriptProxy(this.bridge, 'nativeBridge',
                ['sendInput', 'resize', 'terminalReady', 'viewportChanged', 'openLink', 'copyLink', 'getColorMode', 'terminalRendered', 'getTerminalAppearance', 'terminalAppearanceChanged']);
            })
            .visibility((this.state.phase === 'ready' && !this.host.removed) || (this.host.removed && this.historyAvailable) ? Visibility.Visible : Visibility.Hidden)
          if (this.host.removed && !this.historyAvailable) {
            Column({ space: 8 }) {
              Text('连接已移除').fontSize(15).fontColor($r('app.color.text_primary'))
              Text('当前没有可回看的终端输出。会话和草稿仍保留。').fontSize(12)
                .fontColor($r('app.color.text_secondary')).textAlign(TextAlign.Center)
            }.width('100%').height('100%').padding(20).justifyContent(FlexAlign.Center)
          }
          if (!this.host.removed && this.state.phase !== 'ready') {
            SshConnectionPane({ host: this.host, state: this.state, credentials: this.credentials,
              selectedCredentialId: this.state.credentialId ?? this.host.credentialId ?? '', credentialBusy: this.state.credentialBusy ?? false,
              onSelectCredential: (credential: CredentialInfo) => {
                SshRuntime.manager().selectCredential(this.sessionId, credential.id, credential.kind);
              },
              onManageCredentials: () => { this.dismissKeyboard(); this.onManageCredentials(this.sessionId, this.state.generation); },
              onUseSaved: () => { this.dismissKeyboard(); SshRuntime.manager().useSaved(this.sessionId, true); },
              onConnect: () => { SshRuntime.manager().connect(this.sessionId, this.host, this.directory); },
              onCancel: () => { this.dismissKeyboard(); SshRuntime.manager().disconnect(this.sessionId); },
              onTrust: () => { SshRuntime.manager().trust(this.sessionId); },
              onAuthenticate: (kind: string, secret: string, passphrase: string) => {
                this.dismissKeyboard(); SshRuntime.manager().authenticate(this.sessionId, kind, secret, passphrase);
              } })
          }
        }.width('100%').layoutWeight(1).backgroundColor(this.dark ? '#101114' : '#FFFFFF')
        if (this.host.removed && this.historyAvailable) {
          Text('连接已移除 · 仅查看本次打开期间保留的终端记录').id('terminal-read-only').fontSize(11)
            .fontColor($r('app.color.text_secondary')).width('100%').padding(6)
        }
        if (this.link.length > 0) this.linkActions()
        if (this.appearanceNotice.length > 0) {
          Text(this.appearanceNotice).id('terminal-font-notice').fontSize(12).fontColor($r('app.color.text_secondary'))
            .padding({ left: 8, right: 8, top: 4, bottom: 4 }).width('100%')
        }
        if (this.notice.length > 0) {
          Text(this.notice).id('terminal-notice').fontSize(12).fontColor($r('app.color.text_secondary'))
            .width('100%').padding(8)
        }
      }.width('100%').height('100%').backgroundColor($r('app.color.panel_background'))
    }.width('100%').height('100%')
  }
}
