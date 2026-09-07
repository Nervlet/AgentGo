import { webview } from '@kit.ArkWeb';
import { HostProfile } from '../model/HostProfile';
import { TerminalBridge } from '../service/TerminalBridge';

@Component
export struct TerminalPane {
  @Prop host: HostProfile;
  @StorageProp('isDarkMode')
  @Watch('onThemeChanged')
  private isDarkMode: boolean = false;
  private controller: webview.WebviewController = new webview.WebviewController();
  private bridge: TerminalBridge = new TerminalBridge();

  aboutToAppear(): void {
    this.bridge.setInputHandler((_data: string): void => {
      // The SSH channel write will be connected here.
    });
    this.bridge.setResizeHandler((_columns: number, _rows: number): void => {
      // The SSH PTY resize request will be connected here.
    });
    this.bridge.setReadyHandler((): void => {
      this.syncTerminalTheme();
      this.writeStatus(`Ready for ${this.host.username}@${this.host.hostname}`);
    });
  }

  private onThemeChanged(): void {
    this.syncTerminalTheme();
  }

  private syncTerminalTheme(): void {
    const colorMode = this.isDarkMode ? 'dark' : 'light';
    const script = `window.terminalApi?.setColorMode(${JSON.stringify(colorMode)});`;
    this.controller.runJavaScript(script).catch(() => {});
  }

  private writeStatus(message: string): void {
    const script = `window.terminalApi?.writeln(${JSON.stringify(message)});`;
    this.controller.runJavaScript(script).catch(() => {});
  }

  build() {
    Column() {
      Row({ space: 10 }) {
        Column({ space: 2 }) {
          Text(this.host.name)
            .fontSize(15)
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.text_primary'))
          Text(`${this.host.username}@${this.host.hostname}:${this.host.port}`)
            .fontSize(12)
            .fontColor($r('app.color.text_secondary'))
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)

        Row({ space: 7 }) {
          Text('●')
            .fontSize(10)
            .fontColor($r('app.color.warning_color'))
          Text('Disconnected')
            .fontSize(12)
            .fontColor($r('app.color.status_text'))
        }

        Button('Connect')
          .height(36)
          .fontSize(13)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.accent_content'))
          .backgroundColor($r('app.color.accent_color'))
          .enabled(false)
      }
      .width('100%')
      .height(64)
      .padding({ left: 18, right: 18 })
      .backgroundColor($r('app.color.header_background'))
      .border({ width: { bottom: 1 }, color: $r('app.color.divider_color') })

      Web({ src: $rawfile('terminal/index.html'), controller: this.controller })
        .width('100%')
        .layoutWeight(1)
        .javaScriptAccess(true)
        .domStorageAccess(false)
        .onControllerAttached(() => {
          this.controller.registerJavaScriptProxy(
            this.bridge,
            'nativeBridge',
            ['sendInput', 'resize', 'terminalReady']
          );
        })
    }
    .width('100%')
    .height('100%')
    .backgroundColor($r('app.color.app_background'))
  }
}
