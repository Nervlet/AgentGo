import { webview } from '@kit.ArkWeb';
import { inputMethod } from '@kit.IMEKit';
import { HostProfile } from '../model/HostProfile';
import { TerminalBridge } from '../service/TerminalBridge';
import { SshRuntime } from '../service/ssh/SshRuntime';
import { TerminalState, TerminalListener } from '../service/ssh/SshSessionManager';
import { SshConnectionPane } from './SshConnectionPane';
import { WorkbenchIcon } from './WorkbenchIcon';
@Component
export struct TerminalPane {
  @Prop host: HostProfile;
  @Prop sessionId: string = '';
  @Prop directory: string = '';
  @StorageProp('isDarkMode') @Watch('syncTheme') private dark: boolean = false;
  @State private state: TerminalState = { phase: 'idle', message: '尚未连接', fingerprint: '', previousFingerprint: '', keyType: '', generation: 0 };
  @Prop command: string = '';
  onCommandInput: (value: string) => void = (_value: string): void => {};
  private setCommand(value: string): void { this.command = value; this.onCommandInput(value); }
  private controller: webview.WebviewController = new webview.WebviewController();
  private bridge: TerminalBridge = new TerminalBridge();
  private webReady: boolean = false;
  private listener?: TerminalListener;
  aboutToAppear(): void {
    const manager = SshRuntime.manager();
    this.state = manager.state(this.sessionId);
    this.listener = (state: TerminalState, output: string): void => {
      const generationChanged = state.generation !== this.state.generation;
      this.state = state;
      if (generationChanged && this.webReady) this.controller.runJavaScript('window.terminalApi?.reset()').catch(() => {});
      if (output && this.webReady) this.write(output);
    };
    manager.subscribe(this.sessionId, this.listener);
    this.bridge.setInputHandler((data: string) => { manager.write(this.sessionId, data); });
    this.bridge.setResizeHandler((columns: number, rows: number) => { manager.resize(this.sessionId, columns, rows); });
    this.bridge.setReadyHandler(() => {
      this.webReady = true; this.syncTheme();
      manager.history(this.sessionId).forEach((data: string) => this.write(data));
    });
  }
  aboutToDisappear(): void {
    if (this.listener) SshRuntime.manager().unsubscribe(this.sessionId, this.listener);
    this.listener = undefined; this.webReady = false;
    this.bridge.setInputHandler(() => {}); this.bridge.setResizeHandler(() => {}); this.bridge.setReadyHandler(() => {});
  }
  private dismissKeyboard(): void {
    try {
      this.getUIContext().getFocusController().clearFocus();
      inputMethod.getController().stopInputSession().catch(() => {});
    } catch (_) {}
  }
  private syncTheme(): void {
    if (this.webReady) this.controller.runJavaScript('window.terminalApi?.setColorMode(' + JSON.stringify(this.dark ? 'dark' : 'light') + ')').catch(() => {});
  }
  private write(base64: string): void {
    this.controller.runJavaScript('window.terminalApi?.writeBase64(' + JSON.stringify(base64) + ')').catch(() => {});
  }
  private sendCommand(): void {
    if (this.command.trim() && SshRuntime.manager().write(this.sessionId, this.command + '\r')) this.setCommand('');
  }
  @Builder private shortcuts() {
    Menu() {
      MenuItem({ content: '中断 Ctrl+C' }).onClick(() => { SshRuntime.manager().write(this.sessionId, '\x03'); })
      MenuItem({ content: '补全 Tab' }).onClick(() => { SshRuntime.manager().write(this.sessionId, '\t'); })
      MenuItem({ content: '退出输入 Esc' }).onClick(() => { SshRuntime.manager().write(this.sessionId, '\x1b'); })
      MenuItem({ content: '上一条命令 ↑' }).onClick(() => { SshRuntime.manager().write(this.sessionId, '\x1b[A'); })
      MenuItem({ content: '下一条命令 ↓' }).onClick(() => { SshRuntime.manager().write(this.sessionId, '\x1b[B'); })
      MenuItem({ content: '断开连接' }).onClick(() => { SshRuntime.manager().disconnect(this.sessionId); })
    }
  }
  build() {
    Column() {
      if (this.state.phase === 'ready') {
        Row() {
          Text('已连接 · ' + this.host.name).id('ssh-connected').fontSize(11).fontColor($r('app.color.success_color'))
            .layoutWeight(1).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
          Button({ type: ButtonType.Normal }) { WorkbenchIcon({ name: 'more', iconSize: 17 }) }
            .id('ssh-terminal-menu').width(44).height(44).padding(0).backgroundColor(Color.Transparent).bindMenu(this.shortcuts)
        }.width('100%').height(44).padding({ left: 8 })
      }
      Stack() {
        Web({ src: $rawfile('terminal/index.html'), controller: this.controller }).id('ssh-terminal-web')
          .width('100%').height('100%').javaScriptAccess(true).domStorageAccess(false)
          .fileAccess(false).onlineImageAccess(false)
          // Allow the initial bundled document; prevent later page navigation from retaining the bridge.
          .onOverrideUrlLoading(() => this.webReady)
          .onControllerAttached(() => {
            this.controller.registerJavaScriptProxy(this.bridge, 'nativeBridge', ['sendInput', 'resize', 'terminalReady']);
          })
          .visibility(this.state.phase === 'ready' ? Visibility.Visible : Visibility.Hidden)
        if (this.state.phase !== 'ready') {
          SshConnectionPane({ host: this.host, state: this.state,
            onUseSaved: () => { this.dismissKeyboard(); SshRuntime.manager().useSaved(this.sessionId, true); },
            onConnect: () => { SshRuntime.manager().connect(this.sessionId, this.host, this.directory); },
            onCancel: () => { this.dismissKeyboard(); SshRuntime.manager().disconnect(this.sessionId); },
            onTrust: () => { SshRuntime.manager().trust(this.sessionId); },
            onAuthenticate: (kind: string, secret: string, passphrase: string) => {
              this.dismissKeyboard(); SshRuntime.manager().authenticate(this.sessionId, kind, secret, passphrase);
            } })
        }
      }.width('100%').layoutWeight(1)
      if (this.state.phase === 'ready') {
        Row({ space: 6 }) {
          TextInput({ text: this.command, placeholder: '输入命令，或直接在终端中操作' }).id('terminal-command-input')
            .height(44).layoutWeight(1).fontSize(13).fontFamily('monospace')
            .fontColor($r('app.color.text_primary')).backgroundColor($r('app.color.raised_background'))
            .enterKeyType(EnterKeyType.Send).onChange((value: string) => { this.setCommand(value); }).onSubmit(() => this.sendCommand())
          Button({ type: ButtonType.Normal }) { WorkbenchIcon({ name: 'return', iconSize: 18 }) }
            .id('terminal-command-send').width(44).height(44).padding(0).borderRadius(8)
            .backgroundColor($r('app.color.raised_background')).enabled(this.command.trim().length > 0).onClick(() => this.sendCommand())
        }.width('100%').padding(6)
      }
    }.width('100%').height('100%').backgroundColor($r('app.color.panel_background'))
  }
}
