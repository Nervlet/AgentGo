import { SafeAreaPaint } from '../../../shared/components/SafeAreaPaint';
import { webview } from '@kit.ArkWeb';
import { inputMethod } from '@kit.IMEKit';
import { common } from '@kit.AbilityKit';
import { HostProfile } from '../../../core/ssh/HostProfile';
import { CredentialInfo } from '../../../core/credentials/Credential';
import { TerminalPreferences, defaultTerminalPreferences, scaledTerminalFontSize } from '../../../core/settings/TerminalPreferences';
import { ApplicationRuntime } from '../../../app/ApplicationRuntime';
import { FrameUpdate } from '../../../shared/model/FrameUpdate';
import { ComponentMetrics } from '../../../shared/model/ComponentMetrics';
import { TerminalBridge } from '../service/TerminalBridge';
import { PinchTouchTracker } from '../../../shared/model/PinchTracker';
import { TerminalViewStateStore } from '../service/TerminalViewStateStore';
import { validateTerminalLink, openTerminalLink, copyTerminalLink } from '../service/TerminalLinkService';
import { CredentialRuntime } from '../../../core/credentials/CredentialRuntime';
import { TerminalRuntime } from '../../../core/workspace/TerminalRuntime';
import { SshRuntime } from '../../../core/ssh/SshRuntime';
import { SshConnectionState } from '../../../core/ssh/SshConnectionState';
import { TerminalListener } from '../../../core/ssh/SshSessionManager';
import { SshConnectionPane } from '../../connections/components/SshConnectionPane';
import { WorkbenchIcon } from '../../../shared/components/WorkbenchIcon';
import { ActionLabel } from '../../../shared/components/ActionLabel';
import { TerminalActionsMenu } from './TerminalActionsMenu';
import { TerminalKeyBar } from './TerminalKeyBar';

interface TerminalAppearanceResult {
  status: string;
  applied: boolean;
}

@Component
export struct TerminalPane {
  @Prop @Watch('onHostChanged') host: HostProfile | undefined = undefined;
  @Prop sessionId: string = '';
  @Prop directory: string = '';
  @Prop showStatusBar: boolean = true;
  @Prop @Watch('onVisibilityChanged') visibleInWorkspace: boolean = true;
  @Prop @Watch('onFocusRequestChanged') focusRequest: number = 0;
  onFocusHandled: (request: number) => void = (_request: number): void => {};
  @StorageProp('terminalPreferences') @Watch('syncAppearance')
  private appearance: TerminalPreferences = defaultTerminalPreferences();
  @StorageProp('workbenchForeground') @Watch('onForegroundChanged') private foreground: boolean = true;
  @State private fontPinching: boolean = false;
  @State private fontPreviewSize: number = 0;
  @State private fontSaveError: string = '';
  private fontPinchStartSize: number = 14;
  private fontFrame: FrameUpdate = new FrameUpdate();
  private fontTouch: PinchTouchTracker = new PinchTouchTracker();
  @State private appearanceNotice: string = '';
  @State private webPainted: boolean = false;
  @StorageLink('terminalHelperKeysVisible') @Watch('onHelperKeysVisibilityChanged') private helperKeysVisible: boolean = true;
  @State private controlActive: boolean = false;
  @State private altActive: boolean = false;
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
    const manager = TerminalRuntime.manager(this.host);
    this.state = manager.state(this.sessionId);
    this.historyAvailable = manager.history(this.sessionId).length > 0;
    this.onStateChanged(this.sessionId, this.state);
    this.refreshCredentials();
    this.listener = (state: SshConnectionState, output: string): void => {
      const generationChanged = state.generation !== this.state.generation;
      const credentialsChanged = state.credentialId !== this.state.credentialId ||
        (state.phase === 'auth' && this.state.phase !== 'auth');
      this.state = state;
      if (generationChanged || state.phase !== 'ready') { this.finishFontPinch(); this.clearInputModifiers(); }
      this.onStateChanged(this.sessionId, state);
      if (credentialsChanged) this.refreshCredentials();
      if (generationChanged) {
        TerminalViewStateStore.remove(this.sessionId);
        if (this.webReady) this.javascript('window.terminalApi?.reset(' + state.generation + ')');
      }
      if (output) this.historyAvailable = true;
      if (generationChanged && this.host?.removed && this.webReady) this.restoreHistory();
      if (output && this.webReady) this.write(output);
      this.scheduleTerminalFocus();
    };
    manager.subscribe(this.sessionId, this.listener);
    this.ensureConnection();
    this.bridge.setInputHandler((data: string) => { if (this.terminalInputReady()) manager.write(this.sessionId, data); });
    this.bridge.setControlHandler((pressed: boolean) => {
      if (this.active) this.controlActive = pressed && this.terminalInputReady() && this.helperKeysVisible;
    });
    this.bridge.setAltHandler((pressed: boolean) => {
      if (this.active) this.altActive = pressed && this.terminalInputReady() && this.helperKeysVisible;
    });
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
    this.bridge.setRenderedHandler((generation: number) => {
      if (this.active && generation === this.state.generation) {
        this.webPainted = true; this.scheduleTerminalFocus();
      }
    });
    this.bridge.setReadyHandler(() => {
      this.webReady = true; this.syncAppearance();
      this.onVisibilityChanged();
      this.restoreHistory();
    });
  }

  aboutToDisappear(): void {
    this.finishFontPinch(); this.fontFrame.cancel();
    this.active = false;
    this.finishFocusRequest();
    TerminalRuntime.manager(this.host).setViewVisible(this.sessionId, false);
    if (this.listener) TerminalRuntime.manager(this.host).unsubscribe(this.sessionId, this.listener);
    this.listener = undefined; this.webReady = false; this.webPainted = false;
    this.bridge.setRenderedHandler(() => {}); this.bridge.setAppearanceHandler(() => {});
    this.bridge.setControlHandler(() => {}); this.controlActive = false;
    this.bridge.setAltHandler(() => {}); this.altActive = false;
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
    const manager = TerminalRuntime.manager(this.host);
    manager.setViewVisible(this.sessionId, this.visibleInWorkspace);
    if (this.visibleInWorkspace) TerminalRuntime.ensureConnected(this.sessionId, this.host, this.directory);
  }
  private onHostChanged(): void {
    this.finishFontPinch();
    this.ensureConnection();
    if (this.host?.removed) this.finishFocusRequest();
    if (this.webReady) {
      this.javascript('window.terminalApi?.setReadOnly(' + (this.host?.removed === true) + ')');
      if (this.host?.removed) this.restoreHistory();
    }
  }
  private restoreHistory(): void {
    const saved = TerminalViewStateStore.get(this.sessionId, this.state.generation);
    const history = TerminalRuntime.manager(this.host).history(this.sessionId);
    this.historyAvailable = history.length > 0;
    this.javascript('window.terminalApi?.reset(' + this.state.generation + ')');
    this.javascript('window.terminalApi?.beginRestore(' + this.state.generation + ')');
    this.javascript('window.terminalApi?.setReadOnly(' + (this.host?.removed === true) + ')');
    history.forEach((data: string) => this.write(data));
    this.javascript('window.terminalApi?.endRestore(' + JSON.stringify(saved ?? null) + ')');
  }

  private onVisibilityChanged(): void {
    this.ensureConnection();
    if (!this.visibleInWorkspace) {
      this.clearInputModifiers();
      this.finishFontPinch();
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
      !this.host?.removed && !this.link;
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
    // Settings or Agent changes supersede an in-flight gesture; never overwrite them on release.
    this.fontTouch.cancel(); this.fontFrame.cancel();
    this.fontPinching = false; this.fontPreviewSize = 0; this.fontSaveError = '';
    this.applyAppearance(this.appearance);
  }
  private applyAppearance(value: TerminalPreferences): void {
    this.bridge.setTerminalAppearance(value);
    if (this.webReady) this.javascript('window.terminalApi?.setAppearance(' + this.bridge.getTerminalAppearance() + ')');
  }
  private onForegroundChanged(): void {
    if (!this.foreground) { this.finishFontPinch(); this.clearInputModifiers(); }
  }
  private terminalInputReady(): boolean {
    return this.active && this.foreground && this.visibleInWorkspace && this.webReady && this.webPainted &&
      this.state.phase === 'ready' && !this.host?.removed && !this.link;
  }
  private sendHelperKey(key: string): void {
    if (this.terminalInputReady()) this.javascript('window.terminalApi?.pressKey(' + JSON.stringify(key) + ')');
  }
  private clearInputModifiers(): void {
    this.controlActive = false; this.altActive = false;
    if (this.webReady) this.javascript('window.terminalApi?.clearModifiers()');
  }
  private onHelperKeysVisibilityChanged(): void {
    if (!this.helperKeysVisible) this.clearInputModifiers();
  }
  private setHelperKeysVisible(visible: boolean): void {
    this.clearInputModifiers(); this.helperKeysVisible = visible;
  }
  private fontResizeReady(): boolean {
    return this.active && this.foreground && this.visibleInWorkspace && this.webReady && this.webPainted &&
      ((this.state.phase === 'ready' && !this.host?.removed) || (this.host?.removed === true && this.historyAvailable));
  }
  private onFontTouch(event: TouchEvent): void {
    // Keep the entire terminal touch sequence out of the App font-scale surface.
    // This only stops native bubbling; Web scrolling, taps and selection still receive it.
    event.stopPropagation();
    if (event.type === TouchType.Cancel) {
      this.finishFontPinch(); this.fontTouch.reset(); return;
    }
    if (!this.fontResizeReady()) { this.finishFontPinch(); return; }
    const update = this.fontTouch.update(event);
    if (update.phase === 'start') this.startFontPinch();
    if (update.phase === 'start' || update.phase === 'update') this.updateFontPinch(update.scale);
    if (update.phase === 'end') this.finishFontPinch();
  }
  private startFontPinch(): void {
    if (!this.fontResizeReady()) return;
    this.fontFrame.cancel(); this.finishFocusRequest();
    this.fontPinchStartSize = this.fontPreviewSize || this.appearance.fontSize;
    this.fontPreviewSize = this.fontPinchStartSize;
    this.fontPinching = true; this.fontSaveError = '';
  }
  private updateFontPinch(scale: number): void {
    if (!this.fontPinching || !Number.isFinite(scale) || scale <= 0) return;
    if (!this.fontResizeReady()) { this.finishFontPinch(); return; }
    const size = scaledTerminalFontSize(this.fontPinchStartSize, scale);
    if (size === this.fontPreviewSize) return;
    this.fontPreviewSize = size;
    this.fontFrame.request(this.getUIContext(), (): void => {
      if (this.fontPinching) this.applyFontPreview();
    });
  }
  private applyFontPreview(): void {
    if (this.fontPreviewSize > 0) this.applyAppearance({ fontId: this.appearance.fontId, fontSize: this.fontPreviewSize });
  }
  private finishFontPinch(): void {
    this.fontTouch.cancel();
    if (!this.fontPinching) return;
    this.fontPinching = false; this.fontFrame.cancel();
    this.applyFontPreview(); this.saveFontPreview();
  }
  private saveFontPreview(): void {
    if (this.fontPreviewSize === 0) return;
    if (this.fontPreviewSize === this.appearance.fontSize) {
      this.fontPreviewSize = 0; this.fontSaveError = ''; return;
    }
    try {
      // Preview stays local to this Web; persist and notify other terminals only on release.
      ApplicationRuntime.settings().saveTerminal({ fontId: this.appearance.fontId, fontSize: this.fontPreviewSize });
      this.fontPreviewSize = 0; this.fontSaveError = '';
    } catch (_) {
      // Keep the visible size available for retry instead of silently losing the adjustment.
      this.fontSaveError = '字号未能保存，当前预览已保留。';
    }
  }
  private write(base64: string): void { this.javascript('window.terminalApi?.writeBase64(' + JSON.stringify(base64) + ')'); }
  private showLink(value: string): void {
    const link = validateTerminalLink(value);
    if (!link) { this.notice = '仅支持有效的 HTTP 或 HTTPS 链接'; return; }
    this.clearInputModifiers(); this.dismissKeyboard(); this.link = link; this.notice = '';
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
    TerminalActionsMenu(this.sessionId, this.host?.name ?? '本机 Linux', this.directory, this.host)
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
    Stack({ alignContent: Alignment.BottomEnd }) {
      SafeAreaPaint({ coverTop: false, paintColor: (this.state.phase === 'ready' || this.host?.removed) ?
        $r('app.color.terminal_background') : $r('app.color.panel_background') })
      Column() {
        if (!this.host?.removed && this.state.phase === 'ready' && this.showStatusBar) {
          Text('已连接 · ' + this.host?.name).id('ssh-connected').fontSize(11).fontColor($r('app.color.success_color'))
            .width('100%').height(24).padding({ left: 8 }).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
            .accessibilityText('已连接，长按打开终端快捷键')
            .bindContextMenu(this.terminalMenu, ResponseType.LongPress)
        }
        Stack({ alignContent: Alignment.BottomEnd }) {
          Web({ src: $rawfile('terminal/index.html'), controller: this.controller }).id('ssh-terminal-web')
            .width('100%').height('100%').javaScriptAccess(true).domStorageAccess(false)
            .backgroundColor($r('app.color.terminal_background')).opacity(this.webPainted ? 1 : 0)
            .fileAccess(false).onlineImageAccess(false).zoomAccess(false)
            .onTouch((event: TouchEvent) => this.onFontTouch(event))
            .onFocus(() => { this.webFocused = true; })
            .onBlur(() => { this.webFocused = false; this.finishFocusRequest(); })
            .onOverrideUrlLoading(() => this.webReady)
            .onControllerAttached(() => {
              this.controller.registerJavaScriptProxy(this.bridge, 'nativeBridge',
                ['sendInput', 'resize', 'terminalReady', 'viewportChanged', 'openLink', 'copyLink', 'terminalRendered', 'getTerminalAppearance', 'terminalAppearanceChanged', 'controlModifierChanged', 'altModifierChanged']);
            })
            .visibility((this.state.phase === 'ready' && !this.host?.removed) || (this.host?.removed && this.historyAvailable) ? Visibility.Visible : Visibility.Hidden)
          if (this.fontPinching) {
            Text('字号 ' + this.fontPreviewSize).fontSize(13).fontColor($r('app.color.terminal_foreground'))
              .padding({ left: ComponentMetrics.spaceMd, right: ComponentMetrics.spaceMd,
                top: ComponentMetrics.spaceSm, bottom: ComponentMetrics.spaceSm })
              .backgroundColor($r('app.color.terminal_control_background')).borderRadius(ComponentMetrics.controlRadius)
              .margin({ top: ComponentMetrics.spaceSm }).align(Alignment.Top).hitTestBehavior(HitTestMode.None)
              .accessibilityLevel('no')
          }
          if (this.host?.removed && !this.historyAvailable) {
            Column({ space: 8 }) {
              Text('连接已移除').fontSize(15).fontColor($r('app.color.text_primary'))
              Text('当前没有可回看的终端输出。会话和草稿仍保留。').fontSize(12)
                .fontColor($r('app.color.text_secondary')).textAlign(TextAlign.Center)
            }.width('100%').height('100%').padding(20).justifyContent(FlexAlign.Center)
              .backgroundColor($r('app.color.panel_background'))
          }
          if (this.host && !this.host.removed && this.state.phase !== 'ready') {
            SshConnectionPane({ host: this.host, state: this.state, credentials: this.credentials,
              selectedCredentialId: this.state.credentialId ?? this.host?.credentialId ?? '', credentialBusy: this.state.credentialBusy ?? false,
              onSelectCredential: (credential: CredentialInfo) => {
                SshRuntime.manager().selectCredential(this.sessionId, credential.id, credential.kind);
              },
              onManageCredentials: () => { this.dismissKeyboard(); this.onManageCredentials(this.sessionId, this.state.generation); },
              onUseSaved: () => { this.dismissKeyboard(); SshRuntime.manager().useSaved(this.sessionId, true); },
              onConnect: () => { TerminalRuntime.connect(this.sessionId, this.host, this.directory); },
              onCancel: () => { this.dismissKeyboard(); TerminalRuntime.manager(this.host).disconnect(this.sessionId); },
              onTrust: () => { SshRuntime.manager().trust(this.sessionId); },
              onAuthenticate: (kind: string, secret: string, passphrase: string) => {
                this.dismissKeyboard(); SshRuntime.manager().authenticate(this.sessionId, kind, secret, passphrase);
              } })
          }
          if (!this.host && this.state.phase !== 'ready') {
            Column({ space: 12 }) {
              if (this.state.phase === 'connecting' || this.state.phase === 'closing') LoadingProgress().width(28).height(28)
              Text(this.state.message).id('local-terminal-status').fontSize(ComponentMetrics.typeBody)
                .fontColor($r('app.color.terminal_foreground')).textAlign(TextAlign.Center)
              if (this.state.phase === 'error' || this.state.phase === 'closed' || this.state.phase === 'idle') {
                Button('启动终端', { type: ButtonType.Normal }).id('local-terminal-connect').height(44)
                  .onClick(() => { TerminalRuntime.connect(this.sessionId, undefined, this.directory); })
              }
            }.width('100%').height('100%').padding(20).justifyContent(FlexAlign.Center)
              .backgroundColor($r('app.color.terminal_background'))
          }
          if (!this.host?.removed && this.state.phase === 'ready' && this.helperKeysVisible) {
            TerminalKeyBar({ inputEnabled: this.terminalInputReady(), controlActive: this.controlActive, altActive: this.altActive,
              onKey: (key: string) => this.sendHelperKey(key), onClearModifiers: () => this.clearInputModifiers(),
              onHide: () => this.setHelperKeysVisible(false) }).id('terminal-helper-overlay')
              .width('calc(100% - ' + ComponentMetrics.spaceXs * 2 + 'vp)').margin(ComponentMetrics.spaceXs)
          }
          if (!this.host?.removed && this.state.phase === 'ready' && !this.helperKeysVisible) {
            Button({ type: ButtonType.Normal }) {
              WorkbenchIcon({ name: 'chevron-up', iconSize: ComponentMetrics.iconAction,
                color: $r('app.color.terminal_foreground') })
            }.id('terminal-helper-show').width(ComponentMetrics.touchSize).height(ComponentMetrics.touchSize)
              .padding(0).backgroundColor($r('app.color.terminal_helper_key_background')).borderRadius(ComponentMetrics.controlRadius)
              .margin(ComponentMetrics.spaceXs).focusable(false).focusOnTouch(false)
              .accessibilityText('显示终端辅助按键').onClick(() => this.setHelperKeysVisible(true))
              .onTouch((event: TouchEvent) => event.stopPropagation())
          }
        }.width('100%').layoutWeight(1).backgroundColor($r('app.color.terminal_background'))
        if (this.host?.removed && this.historyAvailable) {
          Text('连接已移除 · 仅查看本次打开期间保留的终端记录').id('terminal-read-only').fontSize(11)
            .fontColor($r('app.color.text_secondary')).width('100%').padding(6)
        }
        if (this.link.length > 0) this.linkActions()
        if (this.fontSaveError.length > 0) {
          Column() {
            Text(this.fontSaveError).fontSize(12).fontColor($r('app.color.error_color')).width('100%')
            Row({ space: ComponentMetrics.spaceSm }) {
              Button('重试保存').id('terminal-font-save-retry').height(ComponentMetrics.touchSize).layoutWeight(1)
                .onClick(() => this.saveFontPreview())
              Button('恢复已保存字号').id('terminal-font-save-reset').height(ComponentMetrics.touchSize).layoutWeight(1)
                .onClick(() => this.syncAppearance())
            }.width('100%')
          }.width('100%').padding(ComponentMetrics.spaceSm)
        }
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
