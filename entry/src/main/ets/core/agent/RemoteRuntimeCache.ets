import { localized } from '../../shared/i18n/Localization';
import { common } from '@kit.AbilityKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { fileIo as fs } from '@kit.CoreFileKit';
import { cryptoFramework } from '@kit.CryptoArchitectureKit';
import { rcp } from '@kit.RemoteCommunicationKit';
import { url } from '@kit.ArkTS';
import { NetworkProxyRuntime } from '../network/NetworkProxyRuntime';

/** A pinned download with HTTPS mirrors. */
export interface DownloadTarget { platform: string; asset: string; sha256: string; size: number; urls: string[]; }

const MAX_CACHE_BYTES: number = 512 * 1024 * 1024;
const CACHE_NAME: RegExp = /^[a-f0-9]{64}\.(?:tar\.gz|partial)$/;

/** Redirects carry no repository token. Only official HTTPS download infrastructure is allowed. */
export function runtimeDownloadAddress(value: string): string {
  const parsed = new url.URL(value);
  const host = parsed.hostname.toLowerCase();
  if (parsed.protocol !== 'https:' || parsed.username || parsed.password || parsed.port || parsed.hash ||
    value.length > 8192 || !(['github.com', 'cnb.cool'].includes(host) || host.endsWith('.githubusercontent.com') ||
      host.endsWith('.cnb.cool') || host.endsWith('.myqcloud.com'))) throw new Error(localized($r('app.string.agent_invalid_runtime_download_url_322')));
  return parsed.toString();
}
export function runtimeContentRange(value: string, offset: number, total: number): void {
  const match = /^bytes (\d+)-(\d+)\/(\d+)$/.exec(value);
  if (!match || Number(match[1]) !== offset || Number(match[3]) !== total ||
    Number(match[2]) !== total - 1) throw new Error(localized($r('app.string.agent_invalid_runtime_resume_response_323')));
}
function headerValue(headers: rcp.ResponseHeaders, name: string): string {
  const key = Object.keys(headers).find((key: string): boolean => key.toLowerCase() === name);
  return key ? String(headers[key]) : '';
}
export class RemoteRuntimeFile {
  path: string;
  private action?: () => void;
  constructor(path: string, release: () => void) { this.path = path; this.action = release; }
  release(): void { const action = this.action; this.action = undefined; action?.(); }
}

/** Bounded disk cache; download/hash/upload never materialize a complete runtime in memory. */
export class RemoteRuntimeCache {
  private static queues: Map<string, Promise<void>> = new Map<string, Promise<void>>();
  private static pins: Map<string, number> = new Map<string, number>();
  private directory: string;
  private cancelled: () => boolean;
  private progress: (message: string) => void;
  constructor(context: common.UIAbilityContext, cancelled: () => boolean, progress: (message: string) => void,
    cacheName: 'remote-runtime' | 'linux-runtime' = 'remote-runtime') {
    this.directory = context.cacheDir + '/' + cacheName; this.cancelled = cancelled; this.progress = progress;
  }
  private check(): void { if (this.cancelled()) throw new Error(localized($r('app.string.agent_connection_paused_it_will_continue_when_you_return_to_307'))); }
  private prepareDirectory(): void {
    if (!fs.accessSync(this.directory)) {
      try { fs.mkdirSync(this.directory, true); }
      catch (error) {
        // Another client may create it after accessSync; only accept a real directory.
        if ((error as BusinessError).code !== 13900015 || !fs.accessSync(this.directory) ||
          !fs.statSync(this.directory).isDirectory()) throw error as Error;
      }
    }
    if (!fs.statSync(this.directory).isDirectory()) throw new Error(localized($r('app.string.agent_runtime_cache_path_is_not_a_directory_check_phone_324')));
  }
  private remove(path: string): void { if (fs.accessSync(path)) fs.unlinkSync(path); }
  private async valid(path: string, target: DownloadTarget): Promise<boolean> {
    this.check();
    if (!fs.accessSync(path) || !fs.statSync(path).isFile() || fs.statSync(path).size !== target.size) return false;
    const digest = cryptoFramework.createMd('SHA256');
    const file = fs.openSync(path, fs.OpenMode.READ_ONLY);
    const buffer = new ArrayBuffer(64 * 1024);
    try {
      let offset = 0;
      while (offset < target.size) {
        this.check();
        const length = fs.readSync(file.fd, buffer, { offset, length: Math.min(buffer.byteLength, target.size - offset) });
        if (length <= 0) return false;
        await digest.update({ data: new Uint8Array(buffer, 0, length) }); offset += length;
      }
      const bytes = (await digest.digest()).data;
      let hex = ''; bytes.forEach((value: number): void => { hex += value.toString(16).padStart(2, '0'); });
      return hex === target.sha256;
    } finally { fs.closeSync(file); }
  }
  private trim(protectedPath: string, reserve: number = 0): void {
    const names = fs.listFileSync(this.directory).filter((name: string): boolean => CACHE_NAME.test(name));
    names.sort((a: string, b: string): number => fs.statSync(this.directory + '/' + a).mtime - fs.statSync(this.directory + '/' + b).mtime);
    let bytes = reserve;
    names.forEach((name: string): void => { bytes += fs.statSync(this.directory + '/' + name).size; });
    for (const name of names) {
      if (bytes <= MAX_CACHE_BYTES) break;
      const path = this.directory + '/' + name;
      if (path === protectedPath || (RemoteRuntimeCache.pins.get(path) ?? 0) > 0) continue;
      const size = fs.statSync(path).size; this.remove(path); bytes -= size;
    }
  }
  acquire(target: DownloadTarget): Promise<RemoteRuntimeFile> {
    const previous = RemoteRuntimeCache.queues.get(this.directory) ?? Promise.resolve();
    const result = previous.then(async (): Promise<RemoteRuntimeFile> => {
      this.check(); this.prepareDirectory();
      const path = this.directory + '/' + target.sha256 + '.tar.gz';
      if (!await this.valid(path, target)) {
        this.remove(path);
        const partial = this.directory + '/' + target.sha256 + '.partial';
        if (fs.accessSync(partial) && fs.statSync(partial).size > target.size) this.remove(partial);
        this.trim(partial, target.size - (fs.accessSync(partial) ? fs.statSync(partial).size : 0));
        let ready = await this.valid(partial, target);
        if (!ready && fs.accessSync(partial) && fs.statSync(partial).size === target.size) this.remove(partial);
        if (!ready) {
          const lease = await NetworkProxyRuntime.acquireLocal();
          try {
            for (const address of target.urls) {
              this.check();
              try {
                await this.download(address, partial, target, lease.proxy);
                this.progress(localized($r('app.string.agent_verifying_phone_cache_325')));
                ready = await this.valid(partial, target);
                if (ready) break;
                this.remove(partial);
              } catch (_) { this.check(); }
            }
          } finally { lease.release(); }
        }
        if (!ready) throw new Error(localized($r('app.string.agent_runtime_download_or_verification_failed_check_the_phone_network_326')));
        fs.renameSync(partial, path);
      } else this.progress(localized($r('app.string.agent_reusing_phone_runtime_cache_327')));
      this.check();
      this.trim(path);
      RemoteRuntimeCache.pins.set(path, (RemoteRuntimeCache.pins.get(path) ?? 0) + 1);
      return new RemoteRuntimeFile(path, (): void => {
        const count = (RemoteRuntimeCache.pins.get(path) ?? 1) - 1;
        if (count > 0) RemoteRuntimeCache.pins.set(path, count); else RemoteRuntimeCache.pins.delete(path);
      });
    });
    const tail = result.then((): void => {}, (): void => {});
    RemoteRuntimeCache.queues.set(this.directory, tail);
    tail.then((): void => { if (RemoteRuntimeCache.queues.get(this.directory) === tail) RemoteRuntimeCache.queues.delete(this.directory); });
    return result;
  }
  private async download(initial: string, path: string, target: DownloadTarget, proxy: rcp.ProxyConfiguration): Promise<void> {
    let address = runtimeDownloadAddress(initial);
    for (let redirects = 0; redirects <= 5; redirects++) {
      this.check();
      const offset = fs.accessSync(path) ? fs.statSync(path).size : 0;
      const file = fs.openSync(path, fs.OpenMode.CREATE | fs.OpenMode.READ_WRITE);
      const session = rcp.createSession();
      let status = 0; let position = offset; let started = false; let failure: Error | undefined;
      let headers: rcp.ResponseHeaders = {}; let lastProgress = 0;
      const timer = setInterval((): void => { if (this.cancelled()) session.cancel(); }, 200);
      try {
        const requestHeaders: Record<string, string> = { 'Accept-Encoding': 'identity' };
        if (offset > 0) requestHeaders['Range'] = 'bytes=' + offset + '-';
        const request = new rcp.Request(address, 'GET', requestHeaders,
          undefined, undefined, undefined, { proxy, transfer: { autoRedirect: false, timeout: { connectMs: 15000, transferMs: 600000 } },
            tracing: { verbose: false, httpEventsHandler: {
              onStatusCodeReceive: (code: number): void => { status = code; },
              onHeaderReceive: (values: rcp.ResponseHeaders): void => { headers = values; },
              onDataReceive: (data: ArrayBuffer): void => {
                if (failure || this.cancelled() || ![200, 206].includes(status)) return;
                try {
                  if (!started) {
                    if (status === 206) runtimeContentRange(headerValue(headers, 'content-range'), offset, target.size);
                    else { fs.truncateSync(file.fd, 0); position = 0; }
                    started = true;
                  }
                  if (position + data.byteLength > target.size) throw new Error(localized($r('app.string.agent_runtime_package_exceeds_the_manifest_size_328')));
                  let written = 0;
                  while (written < data.byteLength) {
                    const chunk = data.slice(written);
                    const count = fs.writeSync(file.fd, chunk, { offset: position, length: chunk.byteLength });
                    if (count <= 0) throw new Error(localized($r('app.string.agent_could_not_write_runtime_cache_329')));
                    written += count; position += count;
                  }
                  if (Date.now() - lastProgress >= 500) {
                    lastProgress = Date.now();
                    this.progress(localized($r('app.string.agent_download_progress'), Math.floor(position * 100 / target.size),
                      (position / 1048576).toFixed(1), (target.size / 1048576).toFixed(1)));
                  }
                } catch (error) { failure = error as Error; session.cancel(); }
              }
            } } });
        const response = await session.fetch(request);
        this.check(); if (failure) throw failure;
        if (response.statusCode >= 300 && response.statusCode < 400) {
          if (redirects === 5) throw new Error(localized($r('app.string.agent_too_many_runtime_download_redirects_331')));
          const location = headerValue(response.headers, 'location');
          if (!location) throw new Error(localized($r('app.string.agent_invalid_runtime_download_redirect_332')));
          address = runtimeDownloadAddress(new url.URL(location, address).toString());
          continue;
        }
        if (response.statusCode === 416) { this.remove(path); throw new Error(localized($r('app.string.agent_the_runtime_package_must_be_downloaded_again_333'))); }
        if (![200, 206].includes(response.statusCode) || !started || position !== target.size) throw new Error(localized($r('app.string.agent_runtime_download_incomplete_334')));
        fs.fsyncSync(file.fd); return;
      } finally { clearInterval(timer); session.close(); fs.closeSync(file); }
    }
  }
}
