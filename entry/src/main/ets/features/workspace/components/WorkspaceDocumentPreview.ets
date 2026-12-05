import { webview } from '@kit.ArkWeb';
import { util } from '@kit.ArkTS';
import { common } from '@kit.AbilityKit';
import { localized } from '../../../shared/i18n/Localization';
import { AppAppearance, defaultAppAppearance } from '../../../core/settings/AppAppearance';
import { DOCUMENT_IMAGE_LIMIT, documentImageMime } from '../../../core/files/FilePreview';
import { MarkdownDocument, renderWorkspaceMarkdown } from '../../../vendor/chat-markdown/index';
import { openTerminalLink } from '../../terminal/service/TerminalLinkService';
import { RemoteReadState } from './RemoteReadState';

interface DocumentImage { data: ArrayBuffer; mime: string; }
const IMAGE_BUDGET: number = 3 * DOCUMENT_IMAGE_LIMIT;

/** A document-only ArkWeb. Its virtual origin is served by the App, never the network. */
@Component
export struct WorkspaceDocumentPreview {
  @Prop @Watch('prepare') source: string = '';
  @Prop @Watch('prepare') path: string = '';
  @Prop @Watch('prepare') scope: string = '';
  @Prop @Watch('prepare') anchor: string = '';
  @StorageProp('isDarkMode') private dark: boolean = false;
  @StorageProp('appAppearance') private appearance: AppAppearance = defaultAppAppearance();
  @StorageProp('appLanguageRevision') private appLanguageRevision: number = 0;
  onImage: (scope: string, path: string, limit: number) => Promise<Uint8Array | undefined> = async () => undefined;
  onOpenFile: (scope: string, path: string, anchor: string) => void = () => {};
  @State private address: string = '';
  @State private failed: boolean = false;
  @State private linkError: string = '';
  private controller: webview.WebviewController = new webview.WebviewController();
  private document?: MarkdownDocument;
  private active: boolean = false;
  private attached: boolean = false;
  private inputKey: string = '';
  private imageRequests: Map<number, Promise<DocumentImage | undefined>> = new Map();
  private imageQueue: Promise<void> = Promise.resolve();
  private imageBudget: number = IMAGE_BUDGET;

  aboutToAppear(): void { this.active = true; this.prepare(); }
  aboutToDisappear(): void {
    this.active = false; this.attached = false; this.document = undefined; this.inputKey = ''; this.imageRequests.clear();
  }
  private prepare(): void {
    if (!this.active) return;
    const key = JSON.stringify([this.scope, this.path, this.anchor, this.source]);
    if (key === this.inputKey && !this.failed) return;
    this.inputKey = key;
    this.failed = false; this.linkError = '';
    this.imageRequests.clear(); this.imageBudget = IMAGE_BUDGET; this.imageQueue = Promise.resolve();
    try {
      const document = renderWorkspaceMarkdown(this.source, this.path, util.generateRandomUUID(false));
      this.document = document;
      this.address = document.address + (this.anchor ? '#' + encodeURIComponent(this.anchor) : '');
      if (this.attached) this.controller.loadUrl(this.address);
    } catch (_) { this.fail(); }
  }
  private fail(): void { this.attached = false; this.document = undefined; this.failed = true; }
  private current(document: MarkdownDocument): boolean { return this.active && this.document === document; }
  private image(document: MarkdownDocument, index: number): Promise<DocumentImage | undefined> {
    const existing = this.imageRequests.get(index);
    if (existing) return existing;
    const scope = this.scope;
    const operation = this.imageQueue.then(async (): Promise<DocumentImage | undefined> => {
      if (!this.current(document) || scope !== this.scope || this.imageBudget <= 0) return undefined;
      const path = document.images[index];
      try {
        const limit = Math.min(DOCUMENT_IMAGE_LIMIT, this.imageBudget);
        const bytes = await this.onImage(scope, path, limit);
        if (!bytes || bytes.length > limit || !this.current(document)) return undefined;
        const mime = documentImageMime(path, bytes);
        if (!mime) return undefined;
        this.imageBudget -= bytes.length;
        return { data: bytes.slice().buffer as ArrayBuffer, mime };
      } catch (_) { return undefined; }
    });
    this.imageRequests.set(index, operation);
    this.imageQueue = operation.then((): void => {}, (): void => {});
    return operation;
  }
  private fill(response: WebResourceResponse, mime: string, data: string | ArrayBuffer, ok: boolean): WebResourceResponse {
    response.setResponseData(data);
    response.setResponseMimeType(mime);
    if (mime.startsWith('text/')) response.setResponseEncoding('utf-8');
    response.setResponseHeader([{ headerKey: 'Cache-Control', headerValue: 'no-store' },
      { headerKey: 'X-Content-Type-Options', headerValue: 'nosniff' }]);
    response.setResponseCode(ok ? 200 : 404);
    response.setReasonMessage(ok ? 'OK' : 'Not Found');
    response.setResponseIsReady(true);
    return response;
  }
  private response(request?: WebResourceRequest): WebResourceResponse {
    const response = new WebResourceResponse();
    const document = this.document;
    const address = request?.getRequestUrl().split('#', 1)[0] ?? '';
    if (document && this.current(document) && request?.getRequestMethod() === 'GET') {
      if (address === document.address) return this.fill(response, 'text/html', document.html, true);
      const prefix = document.address + '/image/';
      const suffix = address.startsWith(prefix) ? address.slice(prefix.length) : '';
      if (!request.isMainFrame() && /^\d{1,2}$/.test(suffix) && Number(suffix) < document.images.length) {
        response.setResponseIsReady(false);
        this.image(document, Number(suffix)).then((image: DocumentImage | undefined): void => {
          if (image && this.current(document)) this.fill(response, image.mime, image.data, true);
          else this.fill(response, 'text/plain', '', false);
        });
        return response;
      }
    }
    return this.fill(response, 'text/plain', '', false);
  }
  private intercept(request?: WebResourceRequest): boolean {
    const document = this.document;
    if (!request || !document || !this.current(document)) return true;
    const address = request.getRequestUrl();
    if (address === document.address || address.startsWith(document.address + '#')) return false;
    const prefix = document.address + '/link/';
    if (!request.isMainFrame() || !request.isRequestGesture() || request.isRedirect() || !address.startsWith(prefix)) return true;
    const index = address.slice(prefix.length);
    if (!/^\d{1,3}$/.test(index)) return true;
    const link = document.links[Number(index)];
    if (!link) return true;
    this.linkError = '';
    if (link.path) this.onOpenFile(this.scope, link.path, link.anchor);
    else if (link.url) {
      openTerminalLink(this.getUIContext().getHostContext() as common.UIAbilityContext, link.url)
        .catch((error: Error): void => { if (this.current(document)) this.linkError = error.message; });
    }
    return true;
  }
  private failureMessage(): string {
    this.appLanguageRevision;
    return localized($r('app.string.workspace_could_not_read_the_workspace_try_again'));
  }
  build() {
    Column() {
      if (this.failed) {
        RemoteReadState({ error: this.failureMessage(), onRetry: (): void => this.prepare() })
      } else if (this.address) {
        if (this.linkError) RemoteReadState({ empty: this.linkError })
        Web({ src: this.address, controller: this.controller, incognitoMode: true })
          .id('workspace-markdown-preview').width('100%').layoutWeight(1)
          .javaScriptAccess(false).domStorageAccess(false).databaseAccess(false).fileAccess(false)
          .mixedMode(MixedMode.None).multiWindowAccess(false).geolocationAccess(false)
          .darkMode(this.dark ? WebDarkMode.On : WebDarkMode.Off).forceDarkAccess(false)
          .textZoomRatio(Math.round(this.appearance.fontSize * 100 / 14))
          .onInterceptRequest(event => this.response(event?.request))
          .onLoadIntercept(event => this.intercept(event?.data))
          .onControllerAttached(() => { this.attached = true; })
          .onErrorReceive(event => { if (event?.request.isMainFrame()) this.fail(); })
          .onRenderExited(() => this.fail())
      }
    }.width('100%').height('100%')
  }
}
