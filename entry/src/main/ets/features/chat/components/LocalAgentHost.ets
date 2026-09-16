import { webview } from '@kit.ArkWeb';
import { LocalAgentRuntime } from '../../../core/agent/local/LocalAgentRuntime';
import { LocalAgentCommand } from '../../../core/agent/local/LocalAgentProtocol';
class LocalAgentBridge {
  post(value: string): void { LocalAgentRuntime.manager().receive(value); }
}
/** A single trusted bundled execution context, independent of the selected chat and layout. */
@Component
export struct LocalAgentHost {
  private controller: webview.WebviewController = new webview.WebviewController();
  private loaded: boolean = false;
  private bridge: LocalAgentBridge = new LocalAgentBridge();
  private attachEngine(): void {
    this.loaded = false;
    LocalAgentRuntime.manager().attach(async (command: LocalAgentCommand): Promise<void> => {
      await this.controller.runJavaScript('globalThis.agentgo.receive(' + JSON.stringify(command) + ')');
    }, () => { this.attachEngine(); this.controller.refresh(); });
  }
  aboutToDisappear(): void { LocalAgentRuntime.manager().detach(); }
  build() {
    Web({ src: $rawfile('mobile-agent/index.html'), controller: this.controller })
      .id('local-agent-engine').width(1).height(1).opacity(0).focusable(false).accessibilityLevel('no-hide-descendants')
      .hitTestBehavior(HitTestMode.None).javaScriptAccess(true).domStorageAccess(false).fileAccess(false).onlineImageAccess(false)
      .onControllerAttached(() => {
        this.controller.registerJavaScriptProxy(this.bridge, 'agentgoNative', ['post']);
        this.attachEngine();
      })
      .onOverrideUrlLoading(() => this.loaded)
      .onPageEnd(() => { this.loaded = true; })
      .onRenderExited(() => { LocalAgentRuntime.manager().detach(); })
  }
}
