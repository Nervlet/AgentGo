import { webview } from '@kit.ArkWeb';
import { ArkWebPage } from '../../../core/browser/ArkWebPage';
import { BrowserAddress, LocalBrowserRequest, LocalBrowserResult,
  LocalBrowserRuntime, browserAddress } from '../../../core/browser/LocalBrowserRuntime';
import { localized } from '../../../shared/i18n/Localization';
import { ComponentMetrics as M } from '../../../shared/model/ComponentMetrics';
import { FormAction } from '../../../shared/components/FormAction';
import { FormFeedback } from '../../../shared/components/FormFeedback';

const LOAD_TIMEOUT_MS: number = 8000;

@Component
export struct LocalBrowserPane {
  @Prop taskId: string = '';
  @Prop hostId: string = '';
  @Prop released: boolean = false;
  @Prop @Watch('onVisibilityChanged') visible: boolean = false;
  @StorageProp('workbenchForeground') @Watch('onVisibilityChanged') private foreground: boolean = false;
  @StorageProp('appLanguageRevision') private appLanguageRevision: number = 0;
  @State private addressDraft: string = '';
  @State private source: string = '';
  @State private error: Resource | undefined = undefined;
  private detachPane?: () => void;
  private attached: boolean = false;
  private loaded: boolean = false;
  private failed: boolean = false;
  private navigation: number = 0;
  private rendererId: number = 0;
  private browserCall?: () => boolean;
  private browserRunId: string = '';
  private controller: webview.WebviewController = new webview.WebviewController();
  private page: ArkWebPage = new ArkWebPage((value: string): Promise<string> => this.controller.executeAIPageCommand(value),
    (): boolean => this.retained() && this.browserCall?.() === true && this.loaded && this.currentAddress() !== undefined,
    (): Promise<void> => LocalBrowserRuntime.requireUnlockedBackground());

  aboutToAppear(): void {
    this.detachPane = LocalBrowserRuntime.attachPane({ hostId: this.hostId, taskId: this.taskId,
      visible: (): boolean => this.active(), retained: (): boolean => this.retained(),
      retainedRenderer: (): number | undefined => this.attached && this.source && !this.failed ? this.rendererId : undefined,
      execute: (request: LocalBrowserRequest, current: () => boolean): Promise<LocalBrowserResult> => this.execute(request, current) });
  }

  aboutToDisappear(): void {
    this.detachPane?.(); this.detachPane = undefined;
    this.navigation++; this.page.invalidate(); this.attached = false;
  }

  private onVisibilityChanged(): void {
    const active = this.active() || (this.retained() && this.browserCall?.() === true);
    if (!active) { this.navigation++; this.page.invalidate(); }
    this.updateEngineActivity(active);
  }

  private updateEngineActivity(active: boolean): void {
    if (!this.attached) return;
    try {
      if (active) this.controller.onActive();
      else this.controller.onInactive();
    } catch (_) { /* ArkWeb may be destroying its renderer. */ }
  }

  private display(resource: Resource): string { this.appLanguageRevision; return localized(resource); }

  private retained(): boolean { return this.detachPane !== undefined && (this.foreground || (this.attached && LocalBrowserRuntime.backgroundAllowed())); }

  private active(): boolean { return this.foreground && this.visible && this.retained(); }

  private currentAddress(): BrowserAddress | undefined {
    if (!this.attached) return undefined;
    try { return browserAddress(this.controller.getUrl()); }
    catch (_) { return undefined; }
  }

  private loadAddress(address: BrowserAddress): number {
    if (this.loaded && this.currentAddress()?.url === address.url) return this.navigation;
    this.error = undefined;
    this.addressDraft = address.url;
    this.loaded = false;
    this.failed = false;
    this.navigation++;
    this.page.navigationStarted();
    try {
      if (this.attached) this.controller.loadUrl(address.url);
      else this.source = address.url;
    } catch (_) { this.fail(); }
    return this.navigation;
  }

  private openAddress(): void {
    if (!this.active()) return;
    const address = browserAddress(this.addressDraft.trim());
    if (!address) { this.error = $r('app.string.browser_address_invalid'); return; }
    this.loadAddress(address);
  }

  private fail(): void {
    this.loaded = false;
    this.failed = true;
    this.page.invalidate();
    this.error = $r('app.string.browser_page_unavailable');
  }

  private intercept(request?: WebResourceRequest): boolean {
    return !request || (request.isMainFrame() && !browserAddress(request.getRequestUrl()));
  }

  private async waitForPage(navigation: number, current: () => boolean): Promise<string> {
    const deadline = Date.now() + LOAD_TIMEOUT_MS;
    while (current() && this.retained() && this.navigation === navigation) {
      if (this.failed) throw new Error('The on-device browser could not load the page.');
      const address = this.currentAddress();
      if (this.loaded && address) return address.url;
      if (Date.now() >= deadline) throw new Error('The page is still loading. Check the browser before taking another action.');
      await new Promise<void>((resolve) => setTimeout(resolve, 50));
    }
    throw new Error('The on-device browser page changed.');
  }

  private async execute(request: LocalBrowserRequest, current: () => boolean): Promise<LocalBrowserResult> {
    if (!current() || !this.retained()) throw new Error('The on-device browser pane is unavailable.');
    if (this.browserCall) throw new Error('The on-device browser is busy.');
    if (this.browserRunId !== request.requestId) { this.browserRunId = request.requestId; this.page.invalidate(); }
    this.browserCall = current;
    this.updateEngineActivity(true);
    try { return await this.executeRequest(request, current); }
    catch (error) {
      if (!this.visible && this.retained() && current()) {
        const reason = (error as Error).message.slice(0, 160);
        throw new Error(reason + ' Return to the original browser tab if needed. Verify the page before repeating any action.');
      }
      throw error as Error;
    } finally {
      this.browserCall = undefined;
      this.updateEngineActivity(this.active());
    }
  }

  private async executeRequest(request: LocalBrowserRequest, current: () => boolean): Promise<LocalBrowserResult> {
    if (request.action === 'open') {
      const address = browserAddress(request.url);
      if (!address) throw new Error('Use an HTTP or HTTPS page address.');
      const loadedUrl = await this.waitForPage(this.loadAddress(address), current);
      return { url: loadedUrl, sent: true };
    }
    if (!this.source) throw new Error(this.released || this.failed ? 'The browser page was released. Use open to load it again.' :
      'The App browser has no page yet. Use the open action first.');
    if (!this.loaded || !this.currentAddress()) throw new Error('The App browser page has not finished loading.');
    if (request.action === 'snapshot') {
      const snapshot = await this.page.snapshot();
      return { title: snapshot.title, nodes: snapshot.nodes };
    }
    if (request.action === 'click') {
      await this.page.click(request.ref ?? '', current);
      return { sent: true };
    }
    return { png: await this.page.screenshot() };
  }

  build() {
    Column({ space: M.spaceSm }) {
      Column({ space: M.spaceXs }) {
        Text(this.display($r('app.string.browser_address'))).fontSize(M.typeCaption).width('100%')
          .fontColor($r('app.color.text_secondary'))
        Row({ space: M.spaceSm }) {
          TextInput({ text: this.addressDraft, placeholder: 'https://' }).id('local-browser-address').layoutWeight(1)
            .type(InputType.URL).onChange((value: string): void => { this.addressDraft = value; this.error = undefined; })
            .onSubmit((): void => this.openAddress())
          FormAction({ actionId: 'local-browser-open', label: this.display($r('app.string.browser_open')),
            onAction: (): void => this.openAddress() })
        }.width('100%')
        if (this.error) FormFeedback({ message: this.display(this.error!), error: true })
        else if (this.released && !this.source) FormFeedback({ message: this.display($r('app.string.browser_page_released')), neutral: true })
      }.padding({ left: M.spaceSm, right: M.spaceSm, top: M.spaceXs }).width('100%')
      if (this.source) {
        Web({ src: this.source, controller: this.controller, incognitoMode: true })
          .width('100%').layoutWeight(1).javaScriptAccess(true).fileAccess(false).multiWindowAccess(false)
          .mixedMode(MixedMode.None).geolocationAccess(false)
          .onPermissionRequest(event => event?.request.deny())
          .onLoadIntercept(event => this.intercept(event?.data))
          .onControllerAttached(() => { this.attached = true; this.rendererId++; this.onVisibilityChanged(); })
          .onPageBegin(() => { this.loaded = false; this.failed = false; this.page.navigationStarted(); })
          .onPageEnd(() => {
            const address = this.currentAddress();
            this.loaded = !this.failed && address !== undefined;
            if (this.loaded && address) this.addressDraft = address.url;
          })
          .onErrorReceive(event => { if (event?.request.isMainFrame()) this.fail(); })
          .onRenderExited(() => {
            this.attached = false; this.source = ''; this.navigation++;
            this.controller = new webview.WebviewController(); this.page.rendererReplaced();
            this.fail(); this.error = $r('app.string.browser_page_released');
          })
      }
    }.width('100%').height('100%')
  }
}
