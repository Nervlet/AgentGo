import { deviceInfo } from '@kit.BasicServicesKit';
import { desktopWindowChrome } from '../../../shared/model/WindowChrome';
import { AppKeyboardFocus } from '../../../shared/model/AppKeyboard';
import { localized } from '../../../shared/i18n/Localization';
import { SafeAreaPaint } from '../../../shared/components/SafeAreaPaint';
import { webview } from '@kit.ArkWeb';
import { inputMethod } from '@kit.IMEKit';
import { common } from '@kit.AbilityKit';
import { HostProfile } from '../../../core/ssh/HostProfile';
import { CredentialInfo } from '../../../core/credentials/Credential';
import { TerminalPreferences, defaultTerminalPreferences, scaledTerminalFontSize,
  MIN_TERMINAL_FONT_SIZE, MAX_TERMINAL_FONT_SIZE } from '../../../core/settings/TerminalPreferences';
import { ApplicationRuntime } from '../../../app/ApplicationRuntime';
import { FrameUpdate } from '../../../shared/model/FrameUpdate';
import { ComponentMetrics } from '../../../shared/model/ComponentMetrics';
import { TerminalBridge } from '../service/TerminalBridge';
import { writeTerminalSelection } from '../service/TerminalClipboard';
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
import { FormAction } from '../../../shared/components/FormAction';
import { IconButton } from '../../../shared/components/IconButton';
import { FormFeedback } from '../../../shared/components/FormFeedback';
import { TerminalActionsMenu } from './TerminalActionsMenu';
import { TerminalKeyBar } from './TerminalKeyBar';

interface TerminalAppearanceResult {
  status: string;
  applied: boolean;
}

@Component
export struct TerminalPane {
  @StorageProp('appLanguageRevision') private appLanguageRevision: number = 0;
  private localized(resource: Resource, ...args: Array<string | number>): string {
    this.appLanguageRevision;
    return localized(resource, ...args);
  }

  @Prop @Watch('onHostChanged') host: HostProfile | undefined = undefined;
  @Prop sessionId: string = '';
  @Prop directory: string = '';
  @Prop insetContent: boolean = false;
  @Prop showStatusBar: boolean = true;
  @Prop @Watch('onVisibilityChanged') visibleInWorkspace: boolean = true;
  @Prop @Watch('onFocusRequestChanged') focusRequest: number = 0;
  onTerminalFocus: () => void = () => {};
  onFocusHandled: (request: number) => void = (_request: number): void => {};
  @StorageProp('terminalPreferences') @Watch('preferencesChanged')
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
  private readonly desktop: boolean = desktopWindowChrome(deviceInfo.deviceType);
  @StorageLink('terminalHelperKeysVisible') @Watch('onHelperKeysVisibilityChanged') private helperKeysVisible: boolean = true;
  @State private controlActive: boolean = false;
  @State private altActive: boolean = false;
  @State private state: SshConnectionState = { phase: 'idle', message: this.localized($r('app.string.workspace_not_connected')), fingerprint: '', previousFingerprint: '', keyType: '', generation: 0 };
  @State private credentials: CredentialInfo[] = [];
  @State private historyAvailable: boolean = false;
  @State private link: string = '';
  @State private notice: string = '';
  @State private linkBusy: boolean = false;
  @State private selectionAvailable: boolean = false;
  private copyingSelection: boolean = false;
  onStateChanged: (id: string, state: SshConnectionState) => void = (_id: string, _state: SshConnectionState): void => {};
  onCancelConnection?: () => void;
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
  private keyboardOwner: number = AppKeyboardFocus.nextOwner();

  aboutToAppear(): void {
    this.active = true;
    const manager = TerminalRuntime.manager();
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
      if (generationChanged || state.phase !== 'ready') this.selectionAvailable = false;
      if (generationChanged) {
        TerminalViewStateStore.remove(this.sessionId);
        this.syncAppearance();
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
      if (this.active) this.controlActive = pressed && this.helperInputReady();
    });
    this.bridge.setAltHandler((pressed: boolean) => {
      if (this.active) this.altActive = pressed && this.helperInputReady();
    });
    this.bridge.setResizeHandler((columns: number, rows: number) => { if (this.visibleInWorkspace) manager.resize(this.sessionId, columns, rows); });
    this.bridge.setViewportHandler((value: string) => {
      TerminalViewStateStore.saveJson(this.sessionId, this.state.generation, value);
    });
    this.bridge.setLinkHandler((value: string) => { this.showLink(value); });
    this.bridge.setCopyLinkHandler((value: string) => { this.copyLink(value); });
    this.bridge.setSelectionHandler((selected: boolean, generation: number) => {
      if (generation === this.state.generation) this.selectionAvailable = selected === true && this.terminalCopyReady();
    });
    this.bridge.setCopySelectionHandler((text: string, generation: number) => { this.copySelectedText(text, generation); });
    this.bridge.setTerminalAppearance(this.currentAppearance());
    this.bridge.setAppearanceHandler((value: string) => {
      if (!this.active) return;
      try {
        const result = JSON.parse(value) as TerminalAppearanceResult;
        if (result.applied) this.appearanceNotice = result.status === 'fallback' ? this.localized($r('app.string.workspace_could_not_load_the_font_using_the_system')) : '';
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
    AppKeyboardFocus.release(this.keyboardOwner);
    this.finishFontPinch(); this.fontFrame.cancel();
    this.active = false;
    this.finishFocusRequest();
    TerminalRuntime.manager().setViewVisible(this.sessionId, false);
    if (this.listener) TerminalRuntime.manager().unsubscribe(this.sessionId, this.listener);
    this.listener = undefined; this.webReady = false; this.webPainted = false; this.selectionAvailable = false;
    this.bridge.setSelectionHandler(() => {}); this.bridge.setCopySelectionHandler(() => {});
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
    } catch (_) { if (this.active) this.notice = this.localized($r('app.string.workspace_credentials_are_temporarily_unavailable_retry_or_enter_them')); }
  }

  private ensureConnection(): void {
    if (!this.active) return;
    const manager = TerminalRuntime.manager();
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
    const history = TerminalRuntime.manager().history(this.sessionId);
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
      this.selectionAvailable = false;
      AppKeyboardFocus.release(this.keyboardOwner);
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
  private preferencesChanged(): void {
    TerminalViewStateStore.setFontSize(this.sessionId, 0);
    this.syncAppearance();
  }
  private currentAppearance(): TerminalPreferences {
    return { fontId: this.appearance.fontId, fontSize: TerminalViewStateStore.fontSize(this.sessionId, this.appearance.fontSize) };
  }
  private claimTerminalFocus(): void {
    this.webFocused = true;
    AppKeyboardFocus.claim(this.keyboardOwner, 'terminal', (action: string) => this.zoomTerminal(action));
    this.onTerminalFocus();
  }
  private zoomTerminal(action: string): void {
    if (!this.webFocused || !this.fontResizeReady() || this.fontPinching) return;
    const current = this.currentAppearance().fontSize;
    const next = action === 'reset' ? this.appearance.fontSize :
      Math.max(MIN_TERMINAL_FONT_SIZE, Math.min(MAX_TERMINAL_FONT_SIZE, current + (action === 'in' ? 1 : -1)));
    TerminalViewStateStore.setFontSize(this.sessionId, next === this.appearance.fontSize ? 0 : next);
    this.applyAppearance(this.currentAppearance());
  }
  private syncAppearance(): void {
    // Settings or Agent changes supersede an in-flight gesture; never overwrite them on release.
    this.fontTouch.cancel(); this.fontFrame.cancel();
    this.fontPinching = false; this.fontPreviewSize = 0; this.fontSaveError = '';
    this.applyAppearance(this.currentAppearance());
  }
  private applyAppearance(value: TerminalPreferences): void {
    this.bridge.setTerminalAppearance(value);
    if (this.webReady) this.javascript('window.terminalApi?.setAppearance(' + this.bridge.getTerminalAppearance() + ')');
  }
  private onForegroundChanged(): void {
    if (!this.foreground) { this.selectionAvailable = false; this.finishFontPinch(); this.clearInputModifiers(); }
    else if (this.webReady) this.javascript('window.terminalApi?.refreshSelection()');
  }
  private terminalInputReady(): boolean {
    return this.active && this.foreground && this.visibleInWorkspace && this.webReady && this.webPainted &&
      this.state.phase === 'ready' && !this.host?.removed && !this.link;
  }
  private contentInsets(): Padding | number {
    if (!this.desktop || !this.insetContent || !(this.host?.removed ? this.historyAvailable : this.state.phase === 'ready')) return 0;
    return { left: ComponentMetrics.spaceSm, right: ComponentMetrics.spaceSm, top: ComponentMetrics.spaceSm, bottom: ComponentMetrics.spaceXs };
  }
  private helperInputReady(): boolean {
    return !this.desktop && this.helperKeysVisible && this.terminalInputReady();
  }
  private sendHelperKey(key: string): void {
    if (this.helperInputReady()) this.javascript('window.terminalApi?.pressKey(' + JSON.stringify(key) + ')');
  }
  private clearInputModifiers(): void {
    this.controlActive = false; this.altActive = false;
    if (this.webReady) this.javascript('window.terminalApi?.clearModifiers()');
  }
  private onHelperKeysVisibilityChanged(): void {
    if (!this.desktop && !this.helperKeysVisible) this.clearInputModifiers();
  }
  private setHelperKeysVisible(visible: boolean): void {
    if (this.desktop) return;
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
    this.fontPinchStartSize = this.fontPreviewSize || this.currentAppearance().fontSize;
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
      this.fontSaveError = this.localized($r('app.string.workspace_could_not_save_the_font_size_your_preview'));
    }
  }
  private write(base64: string): void { this.javascript('window.terminalApi?.writeBase64(' + JSON.stringify(base64) + ')'); }
  private showLink(value: string): void {
    const link = validateTerminalLink(value);
    if (!link) { this.notice = this.localized($r('app.string.workspace_only_valid_http_or_https_links_are_supported')); return; }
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
    try {
      await copyTerminalLink(value);
      if (!this.active) return;
      // A finished copy is confirmed with a toast; only failures stay in the inline notice.
      this.notice = '';
      try { this.getUIContext().getPromptAction().showToast({ message: this.localized($r('app.string.workspace_link_copied')) }); } catch (_) {}
    }
    catch (error) { if (this.active) this.notice = (error as Error).message; }
  }

  private terminalCopyReady(): boolean {
    return this.active && this.foreground && this.visibleInWorkspace && this.webReady && this.webPainted &&
      (this.host?.removed ? this.historyAvailable : this.state.phase === 'ready');
  }

  private async copySelectedText(text: string, generation: number): Promise<void> {
    if (!this.terminalCopyReady() || generation !== this.state.generation || this.copyingSelection) return;
    if (typeof text !== 'string' || text.length === 0) return;
    this.copyingSelection = true;
    try {
      await writeTerminalSelection(text);
      if (!this.terminalCopyReady() || generation !== this.state.generation) return;
      this.notice = '';
      try { this.getUIContext().getPromptAction().showToast({ message: this.localized($r('app.string.chat_copied')) }); } catch (_) {}
    } catch (_) {
      if (this.terminalCopyReady() && generation === this.state.generation) this.notice = this.localized($r('app.string.workspace_could_not_copy_try_again'));
    } finally { this.copyingSelection = false; }
  }

  private requestSelectionCopy(): void {
    if (this.selectionAvailable && this.terminalCopyReady()) this.javascript('window.terminalApi?.copySelection()');
  }

  @Builder private terminalMenu() {
    TerminalActionsMenu(this.sessionId, this.host?.name ?? '', this.directory, this.host)
  }

  @Builder private linkActions() {
    Column({ space: 0 }) {
      Text(this.link).fontSize(ComponentMetrics.typeCaption).fontColor($r('app.color.text_secondary')).maxLines(2).width('100%')
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .padding({ left: ComponentMetrics.spaceSm, right: ComponentMetrics.spaceSm, top: ComponentMetrics.spaceSm })
      Row({ space: ComponentMetrics.spaceLg }) {
        FormAction({ actionId: 'terminal-link-open', label: this.localized($r('app.string.workspace_open_link')), icon: 'link', quiet: true,
          available: !this.linkBusy, onAction: (): void => { this.openLink(); } })
        FormAction({ actionId: 'terminal-link-copy', label: this.localized($r('app.string.workspace_copy_link')), icon: 'copy', quiet: true,
          onAction: (): void => { this.copyLink(this.link); } })
        Blank()
        IconButton({ icon: 'close', label: this.localized($r('app.string.workspace_collapse_link_actions')), buttonId: 'terminal-link-dismiss',
          iconSize: ComponentMetrics.iconInline, onAction: (): void => { this.link = ''; this.notice = ''; } })
      }.width('100%').padding({ left: ComponentMetrics.spaceSm })
    }.width('100%').backgroundColor($r('app.color.raised_background'))
  }

  build() {
    Stack({ alignContent: Alignment.BottomEnd }) {
      SafeAreaPaint({ coverTop: false, paintColor: (this.state.phase === 'ready' || this.host?.removed) ?
        $r('app.color.terminal_background') : $r('app.color.panel_background') })
      Column() {
        if (!this.host?.removed && this.state.phase === 'ready' && this.showStatusBar) {
          Text(this.localized($r('app.string.workspace_connected_host'), this.host?.name ?? '')).id('ssh-connected').fontSize(ComponentMetrics.typeCaption).fontColor($r('app.color.success_color'))
            .width('100%').constraintSize({ minHeight: ComponentMetrics.spaceXl }).padding({ left: ComponentMetrics.spaceSm })
            .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
            .accessibilityText($r('app.string.workspace_connected_touch_and_hold_for_terminal_shortcuts'))
            .bindContextMenu(this.terminalMenu, ResponseType.LongPress)
        }
        Stack({ alignContent: Alignment.BottomEnd }) {
          Web({ src: $rawfile('terminal/index.html'), controller: this.controller }).id('ssh-terminal-web')
            .width('100%').height('100%').javaScriptAccess(true).domStorageAccess(false)
            .backgroundColor($r('app.color.terminal_background')).opacity(this.webPainted ? 1 : 0)
            .fileAccess(false).onlineImageAccess(false).zoomAccess(false)
            .onTouch((event: TouchEvent) => this.onFontTouch(event))
            .onFocus(() => this.claimTerminalFocus())
            .onBlur(() => { this.webFocused = false; AppKeyboardFocus.release(this.keyboardOwner); this.finishFocusRequest(); })
            .onOverrideUrlLoading(() => this.webReady)
            .onControllerAttached(() => {
              this.controller.registerJavaScriptProxy(this.bridge, 'nativeBridge',
                ['sendInput', 'resize', 'terminalReady', 'viewportChanged', 'openLink', 'copyLink', 'terminalRendered', 'getTerminalAppearance',
                  'terminalAppearanceChanged', 'controlModifierChanged', 'altModifierChanged', 'terminalSelectionChanged', 'copyTerminalSelection']);
            })
            .visibility((this.state.phase === 'ready' && !this.host?.removed) || (this.host?.removed && this.historyAvailable) ? Visibility.Visible : Visibility.Hidden)
          if (this.selectionAvailable && this.terminalCopyReady() && !this.fontPinching) {
            IconButton({ buttonId: 'terminal-copy-selection', icon: 'copy', filled: true,
              color: $r('app.color.text_primary'), label: this.localized($r('app.string.workspace_terminal_copy_selection')),
              onAction: () => this.requestSelectionCopy() })
              .margin(ComponentMetrics.spaceXs).align(Alignment.TopEnd).focusOnTouch(false)
          }
          if (this.fontPinching) {
            Text(this.localized($r('app.string.workspace_font_size_value'), this.fontPreviewSize)).fontSize(ComponentMetrics.typeBody).fontColor($r('app.color.terminal_foreground'))
              .padding({ left: ComponentMetrics.spaceMd, right: ComponentMetrics.spaceMd,
                top: ComponentMetrics.spaceSm, bottom: ComponentMetrics.spaceSm })
              .backgroundColor($r('app.color.terminal_control_background')).borderRadius(ComponentMetrics.controlRadius)
              .margin({ top: ComponentMetrics.spaceSm }).align(Alignment.Top).hitTestBehavior(HitTestMode.None)
              .accessibilityLevel('no')
          }
          if (this.host?.removed && !this.historyAvailable) {
            Column({ space: ComponentMetrics.spaceSm }) {
              Text($r('app.string.workspace_connection_removed')).fontSize(ComponentMetrics.typeLabel).fontColor($r('app.color.text_primary'))
              Text($r('app.string.workspace_no_terminal_output_is_available_to_review_your')).fontSize(ComponentMetrics.typeCaption)
                .fontColor($r('app.color.text_secondary')).textAlign(TextAlign.Center)
            }.width('100%').height('100%').padding(ComponentMetrics.pageInset).justifyContent(FlexAlign.Center)
              .backgroundColor($r('app.color.panel_background'))
          }
          if (this.host && !this.host.removed && this.state.phase !== 'ready') {
            SshConnectionPane({ terminalSurface: true, host: this.host, state: this.state, credentials: this.credentials,
              selectedCredentialId: this.state.credentialId ?? this.host?.credentialId ?? '', credentialBusy: this.state.credentialBusy ?? false,
              onSelectCredential: (credential: CredentialInfo) => {
                SshRuntime.manager().selectCredential(this.sessionId, credential.id, credential.kind);
              },
              onManageCredentials: () => { this.dismissKeyboard(); this.onManageCredentials(this.sessionId, this.state.generation); },
              onUseSaved: () => { this.dismissKeyboard(); SshRuntime.manager().useSaved(this.sessionId, true); },
              onConnect: () => { TerminalRuntime.connect(this.sessionId, this.host, this.directory); },
              onCancel: () => {
                this.dismissKeyboard();
                if (this.onCancelConnection) this.onCancelConnection();
                else TerminalRuntime.manager().disconnect(this.sessionId);
              },
              onTrust: () => { SshRuntime.manager().trust(this.sessionId); },
              onAuthenticate: (kind: string, secret: string, passphrase: string) => {
                this.dismissKeyboard(); SshRuntime.manager().authenticate(this.sessionId, kind, secret, passphrase);
              } })
          }
          if (!this.desktop && !this.host?.removed && this.state.phase === 'ready') {
            if (this.helperKeysVisible) {
              TerminalKeyBar({ inputEnabled: this.terminalInputReady(), controlActive: this.controlActive, altActive: this.altActive,
                onKey: (key: string) => this.sendHelperKey(key), onClearModifiers: () => this.clearInputModifiers(),
                onHide: () => this.setHelperKeysVisible(false) }).id('terminal-helper-overlay')
                .width('calc(100% - ' + ComponentMetrics.spaceXs * 2 + 'vp)').margin(ComponentMetrics.spaceXs)
            } else {
              Button({ type: ButtonType.Normal }) {
                WorkbenchIcon({ name: 'chevron-up', iconSize: ComponentMetrics.iconAction,
                  color: $r('app.color.terminal_foreground') })
              }.id('terminal-helper-show').width(ComponentMetrics.touchSize).height(ComponentMetrics.touchSize)
                .padding(0).backgroundColor($r('app.color.terminal_helper_key_background')).borderRadius(ComponentMetrics.controlRadius)
                .margin(ComponentMetrics.spaceXs).focusable(false).focusOnTouch(false)
                .accessibilityText($r('app.string.workspace_show_terminal_helper_keys')).onClick(() => this.setHelperKeysVisible(true))
                .onTouch((event: TouchEvent) => event.stopPropagation())
            }
          }
        }.width('100%').layoutWeight(1).backgroundColor($r('app.color.terminal_background'))
          .padding(this.contentInsets())
        if (this.host?.removed && this.historyAvailable) {
          Text($r('app.string.workspace_connection_removed_showing_only_terminal_history_retained_during')).id('terminal-read-only').fontSize(ComponentMetrics.typeCaption)
            .fontColor($r('app.color.text_secondary')).width('100%').padding(6)
        }
        if (this.link.length > 0) this.linkActions()
        if (this.fontSaveError.length > 0) {
          Column({ space: ComponentMetrics.spaceSm }) {
            FormFeedback({ message: this.fontSaveError, error: true })
            Flex({ wrap: FlexWrap.Wrap }) {
              FormAction({ actionId: 'terminal-font-save-retry', label: this.localized($r('app.string.workspace_retry_save')), primary: true,
                onAction: (): void => this.saveFontPreview() }).margin({ right: ComponentMetrics.spaceSm, bottom: ComponentMetrics.spaceXs })
              FormAction({ actionId: 'terminal-font-save-reset', label: this.localized($r('app.string.workspace_restore_saved_font_size')),
                onAction: (): void => this.syncAppearance() }).margin({ bottom: ComponentMetrics.spaceXs })
            }.width('100%')
          }.width('100%').padding(ComponentMetrics.spaceSm)
        }
        if (this.appearanceNotice.length > 0) {
          Text(this.appearanceNotice).id('terminal-font-notice').fontSize(ComponentMetrics.typeCaption).fontColor($r('app.color.text_secondary'))
            .padding({ left: ComponentMetrics.spaceSm, right: ComponentMetrics.spaceSm, top: ComponentMetrics.spaceXs, bottom: ComponentMetrics.spaceXs }).width('100%')
        }
        if (this.notice.length > 0) {
          // Notices are failures of a link or credential action; confirmations use toasts.
          Row() { FormFeedback({ message: this.notice, error: true }) }.id('terminal-notice').width('100%').padding(ComponentMetrics.spaceSm)
        }
      }.width('100%').height('100%').backgroundColor($r('app.color.panel_background'))
    }.width('100%').height('100%')
  }
}
