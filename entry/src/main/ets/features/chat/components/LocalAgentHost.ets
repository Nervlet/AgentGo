import { webview } from '@kit.ArkWeb';
import { LocalAgentRuntime } from '../../../core/agent/local/LocalAgentRuntime';
import { LocalAgentCommand } from '../../../core/agent/local/LocalAgentProtocol';
// ArkWeb gives resource:// pages an opaque origin, which cannot create a Worker.
// Every request is served from this exact bundled allowlist; this is not a server.
const LOCAL_AGENT_ORIGIN: string = 'https://local-agent.agentgo.invalid';
const LOCAL_AGENT_ASSETS: string[] = ['index.html', 'agent.js', 'codemode-worker.js'];
class LocalAgentBridge {
  post(value: string): void { LocalAgentRuntime.manager().receive(value); }
}
/** A single trusted bundled execution context, independent of the selected chat and layout. */
@Component
export struct LocalAgentHost {
  private controller: webview.WebviewController = new webview.WebviewController();
  private loaded: boolean = false;
  private bridge: LocalAgentBridge = new LocalAgentBridge();
  private bundledResponse(url: string): WebResourceResponse {
    const response = new WebResourceResponse();
    const asset = LOCAL_AGENT_ASSETS.find(name => url === `${LOCAL_AGENT_ORIGIN}/mobile-agent/${name}`);
    if (asset !== undefined) {
      response.setResponseData($rawfile(`mobile-agent/${asset}`));
      response.setResponseMimeType(asset === 'index.html' ? 'text/html' : 'text/javascript');
      response.setResponseCode(200);
      response.setReasonMessage('OK');
    } else {
      response.setResponseData('');
      response.setResponseMimeType('text/plain');
      response.setResponseCode(404);
      response.setReasonMessage('Not Found');
    }
    response.setResponseEncoding('utf-8');
    response.setResponseIsReady(true);
    return response;
  }
  private attachEngine(): void {
    this.loaded = false;
    LocalAgentRuntime.manager().attach(async (command: LocalAgentCommand): Promise<void> => {
      await this.controller.runJavaScript('globalThis.agentgo.receive(' + JSON.stringify(command) + ')');
    }, () => { this.attachEngine(); this.controller.refresh(); });
  }
  aboutToDisappear(): void { LocalAgentRuntime.manager().detach(); }
  build() {
    Web({ src: `${LOCAL_AGENT_ORIGIN}/mobile-agent/index.html`, controller: this.controller })
      .id('local-agent-engine').width(1).height(1).opacity(0).focusable(false).accessibilityLevel('no-hide-descendants')
      .hitTestBehavior(HitTestMode.None).javaScriptAccess(true).domStorageAccess(false).fileAccess(false).onlineImageAccess(false)
      .onInterceptRequest(event => this.bundledResponse(event?.request.getRequestUrl() ?? ''))
      .onControllerAttached(() => {
        this.controller.registerJavaScriptProxy(this.bridge, 'agentgoNative', ['post']);
        this.attachEngine();
      })
      .onOverrideUrlLoading(() => this.loaded)
      .onPageEnd(() => { this.loaded = true; })
      .onRenderExited(() => { LocalAgentRuntime.manager().detach(); })
  }
}
