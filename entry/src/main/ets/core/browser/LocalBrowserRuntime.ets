import { url } from '@kit.ArkTS';
import { deviceInfo, screenLock } from '@kit.BasicServicesKit';
import { HostProfile } from '../ssh/HostProfile';
import { BrowserNode } from './ArkWebPage';

export type LocalBrowserAction = 'open' | 'snapshot' | 'click' | 'screenshot';
export interface LocalBrowserRequest {
  id: string; sessionId: string; requestId: string;
  action: LocalBrowserAction; url?: string; ref?: string;
}
export interface LocalBrowserResult { url?: string; title?: string; nodes?: BrowserNode[]; png?: string; sent?: boolean; }
export interface LocalBrowserReply { id: string; result?: LocalBrowserResult; error?: string; }
export interface BrowserAddress { url: string; }

export function appArkWebAvailable(): boolean {
  try { return deviceInfo.distributionOSApiVersion >= 260000 && canIUse('SystemCapability.Web.Webview.Core'); }
  catch (_) { return false; }
}

export function desktopArkWebAvailable(): boolean {
  try { return appArkWebAvailable() && (deviceInfo.deviceType === 'pc' || deviceInfo.deviceType === '2in1'); }
  catch (_) { return false; }
}

export function localArkWebHost(host?: HostProfile): boolean {
  return !!host && !host.removed && host.localEnvironment === 'hishell' && host.hostname === '127.0.0.1' && desktopArkWebAvailable();
}

export function workspaceArkWebAvailable(onDevice: boolean, host?: HostProfile): boolean {
  return onDevice ? appArkWebAvailable() : localArkWebHost(host);
}

/** No implicit protocol changes, app schemes or embedded credentials. */
export function browserAddress(input?: string): BrowserAddress | undefined {
  if (typeof input !== 'string' || input.length > 2048 || !/^https?:\/\//i.test(input) || /[\x00-\x20\\]/.test(input)) return undefined;
  try {
    const parsed = new url.URL(input);
    if (parsed.username || parsed.password || !parsed.hostname || !['https:', 'http:'].includes(parsed.protocol)) return undefined;
    return { url: parsed.href };
  } catch (_) { return undefined; }
}

function identifier(value: string | undefined, maximum: number): boolean {
  return typeof value === 'string' && value.length <= maximum && /^[a-zA-Z0-9_-]+$/.test(value);
}

export function validLocalBrowserRequest(value?: LocalBrowserRequest): boolean {
  if (!value || !identifier(value.id, 100) || !identifier(value.sessionId, 100) || !identifier(value.requestId, 160)) return false;
  if (value.action === 'open') return value.ref === undefined && !!browserAddress(value.url);
  if (value.action === 'click') return value.url === undefined && typeof value.ref === 'string' && /^s\d{1,12}-\d{1,3}$/.test(value.ref);
  return (value.action === 'snapshot' || value.action === 'screenshot') && value.ref === undefined && value.url === undefined;
}

export interface LocalBrowserContinuation {
  current: (hostId: string, taskId: string) => boolean;
}

export interface LocalBrowserPresenter {
  available: (hostId: string, taskId: string) => boolean;
  unavailableReason?: (hostId: string, taskId: string) => string;
  epoch?: () => number;
  continuationAllowed?: (hostId: string, taskId: string) => boolean;
  prepareHidden?: (hostId: string, taskId: string) => void;
  show: (hostId: string, taskId: string, current: () => boolean) => Promise<void>;
}

export interface LocalBrowserEndpoint {
  hostId: string;
  taskId: string;
  visible: () => boolean;
  retained?: () => boolean;
  retainedRenderer?: () => number | undefined;
  execute: (request: LocalBrowserRequest, current: () => boolean) => Promise<LocalBrowserResult>;
}

/** In-memory identity only; never serialize a browser grant or retain a closed WebView. */
export interface RetainedBrowserTab {
  hostId: string;
  taskId: string;
  mountId: number;
  rendererId: number;
}
interface RegisteredBrowserTab { mountId: number; pane: LocalBrowserEndpoint; }

/** Opens the foreground chat's own App pane on demand. Never selects another chat or replays a request. */
export class LocalBrowserRuntime {
  private static presenter?: LocalBrowserPresenter;
  private static endpoints: Map<string, RegisteredBrowserTab> = new Map<string, RegisteredBrowserTab>();
  private static nextMountId: number = 0;
  private static foregroundEpoch: number = 0;
  private static backgroundBudget: () => boolean = (): boolean => false;
  private static remoteActivity: (taskId: string, active: boolean) => void = (_taskId: string, _active: boolean): void => {};

  static setBackgroundPolicy(budget: () => boolean, activity: (taskId: string, active: boolean) => void): void {
    LocalBrowserRuntime.backgroundBudget = budget;
    LocalBrowserRuntime.remoteActivity = activity;
  }

  static backgroundAllowed(): boolean { return desktopArkWebAvailable() && LocalBrowserRuntime.backgroundBudget(); }

  static trackRemoteTurn(taskId: string, active: boolean): void { LocalBrowserRuntime.remoteActivity(taskId, active); }

  static async requireUnlockedBackground(): Promise<void> {
    if (!LocalBrowserRuntime.backgroundAllowed()) return;
    let timer = -1;
    try {
      const locked = await Promise.race([screenLock.isScreenLocked(), new Promise<boolean>((resolve) => { timer = setTimeout(() => resolve(true), 500); })]);
      if (!locked) return;
    } catch (_) {
      // An unknown screen state is not permission to operate a hidden page.
    } finally { if (timer !== -1) clearTimeout(timer); }
    throw new Error('The device is locked or its lock state is unavailable. Unlock it before using the browser.');
  }

  static attachPresenter(value: LocalBrowserPresenter): () => void {
    LocalBrowserRuntime.presenter = value;
    return (): void => {
      if (LocalBrowserRuntime.presenter !== value) return;
      LocalBrowserRuntime.presenter = undefined;
      LocalBrowserRuntime.endpoints.clear();
    };
  }

  static attachPane(value: LocalBrowserEndpoint): () => void {
    const tab: RegisteredBrowserTab = { mountId: ++LocalBrowserRuntime.nextMountId, pane: value };
    LocalBrowserRuntime.endpoints.set(value.taskId, tab);
    return (): void => {
      if (LocalBrowserRuntime.endpoints.get(value.taskId) === tab) LocalBrowserRuntime.endpoints.delete(value.taskId);
    };
  }

  static rememberTab(hostId: string, taskId: string): RetainedBrowserTab | undefined {
    const tab = LocalBrowserRuntime.endpoints.get(taskId);
    if (!tab || tab.pane.hostId !== hostId) return undefined;
    const rendererId = tab.pane.retainedRenderer?.();
    return rendererId === undefined ? undefined : { hostId, taskId, mountId: tab.mountId, rendererId };
  }

  static sameTab(previous: RetainedBrowserTab): boolean {
    const tab = LocalBrowserRuntime.rememberTab(previous.hostId, previous.taskId);
    return tab?.mountId === previous.mountId && tab.rendererId === previous.rendererId;
  }

  /** Called only by the native send action, never from model tools. */
  static continueAfterSwitch(hostId: string, taskId: string): LocalBrowserContinuation | undefined {
    const presenter = LocalBrowserRuntime.presenter;
    if (!presenter?.available(hostId, taskId) || !presenter.continuationAllowed || !presenter.prepareHidden) return undefined;
    const epoch = LocalBrowserRuntime.foregroundEpoch;
    return { current: (host: string, task: string): boolean => host === hostId && task === taskId &&
      LocalBrowserRuntime.presenter === presenter && LocalBrowserRuntime.foregroundEpoch === epoch };
  }

  static revokeContinuations(): void { LocalBrowserRuntime.foregroundEpoch++; }

  static available(hostId: string, taskId: string, continuation?: LocalBrowserContinuation): boolean {
    const presenter = LocalBrowserRuntime.presenter;
    return presenter?.available(hostId, taskId) === true || (continuation?.current(hostId, taskId) === true &&
      presenter?.continuationAllowed?.(hostId, taskId) === true);
  }

  static async call(hostId: string, request: LocalBrowserRequest, current: () => boolean,
    continuation?: LocalBrowserContinuation, restoredTab?: RetainedBrowserTab): Promise<LocalBrowserResult> {
    const presenter = LocalBrowserRuntime.presenter;
    if (!presenter || !validLocalBrowserRequest(request)) throw new Error('The on-device browser is unavailable.');
    const taskId = request.sessionId;
    const sameTab = (): boolean => !restoredTab || (restoredTab.hostId === hostId && restoredTab.taskId === taskId && LocalBrowserRuntime.sameTab(restoredTab));
    if (!sameTab()) throw new Error('The original browser page was released. No page was reopened during recovery.');
    const epoch = presenter.epoch?.();
    const foreground = (): boolean => presenter.epoch?.() === epoch && presenter.available(hostId, taskId);
    const continued = (): boolean => !restoredTab && continuation?.current(hostId, taskId) === true &&
      presenter.continuationAllowed?.(hostId, taskId) === true;
    const stillCurrent = (): boolean => current() && LocalBrowserRuntime.presenter === presenter && sameTab() && (foreground() || continued());
    const find = (): LocalBrowserEndpoint | undefined => LocalBrowserRuntime.findPane(hostId, taskId, continued());
    if (!current()) throw new Error('The browser run is no longer active.');
    if (!stillCurrent()) throw new Error(presenter.unavailableReason?.(hostId, request.sessionId) ||
      'The browser is only available in the foreground chat that started this run.');
    let pane = LocalBrowserRuntime.findPane(hostId, taskId, !foreground() && continued());
    if (!pane) {
      if (LocalBrowserRuntime.backgroundAllowed()) throw new Error('The original browser is not open. Bring AgentGo to the foreground to open it.');
      if (foreground()) await presenter.show(hostId, taskId, stillCurrent);
      else if (continued()) presenter.prepareHidden?.(hostId, taskId);
      for (let attempt = 0; attempt < 60 && stillCurrent(); attempt++) {
        pane = find();
        if (pane) break;
        await new Promise<void>((resolve) => setTimeout(resolve, 40));
      }
    }
    if (!pane) {
      if (!stillCurrent()) throw new Error('The browser chat changed while the pane was opening. No operation was performed.');
      throw new Error('The App browser pane did not open.');
    }
    const isActive = (): boolean => stillCurrent() && find() === pane;
    if (LocalBrowserRuntime.backgroundAllowed()) await LocalBrowserRuntime.requireUnlockedBackground();
    if (!isActive()) throw new Error('The on-device browser session ended.');
    const result = await pane.execute(request, isActive);
    if (!isActive()) throw new Error('The on-device browser session ended.');
    return result;
  }

  private static findPane(hostId: string, taskId: string, includeHidden: boolean): LocalBrowserEndpoint | undefined {
    const pane = LocalBrowserRuntime.endpoints.get(taskId)?.pane;
    return pane?.hostId === hostId && (pane.visible() || (includeHidden && pane.retained?.() === true)) ? pane : undefined;
  }
}
