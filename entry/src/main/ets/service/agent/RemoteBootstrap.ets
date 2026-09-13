import { common } from '@kit.AbilityKit';
import { util } from '@kit.ArkTS';
import { HostProfile } from '../../model/HostProfile';
import { RemoteDataChannel, RemoteExecResult } from './RemoteDataChannel';
import { CachedRemoteInstallation, RemoteInstallationCache, remoteInstallationKey } from './RemoteInstallationCache';
export interface RemoteTarget { platform: string; asset: string; sha256: string; size: number; }
export interface RemoteManifest { format: number; version: string; targets: RemoteTarget[]; }
export interface RemoteInstallation { version: string; command: string; cacheRecord?: CachedRemoteInstallation; }
export const REMOTE_INSTALLATION_MISSING_SENTINEL: string = 'NERVLET_INSTALLATION_MISSING_V1';
export const REMOTE_INSTALLATION_MISSING_EXIT_CODE: number = 72;
export interface RemoteProbe { home: string; platform: string; }
export type RemoteChannelFactory = (onData: (data: string) => void) => RemoteDataChannel;
export function remoteShellQuote(value: string): string {
  if (value.indexOf('\0') >= 0) throw new Error('远端路径无效');
  return "'" + value.replace(/'/g, "'\"'\"'") + "'";
}
/** The SSH login shell may be fish; bootstrap scripts explicitly use POSIX sh. */
export function remoteExecCommand(script: string): string { return '/bin/sh -c ' + remoteShellQuote(script); }
export function remotePlatform(system: string, architecture: string): string {
  if (system === 'Darwin' && architecture === 'arm64') return 'darwin-arm64';
  if (system === 'Linux' && architecture === 'x86_64') return 'linux-x64';
  throw new Error('第一版远端环境支持 Apple 芯片 Mac 和 Linux x64；当前系统为 ' + system + ' ' + architecture);
}
export function parseRemoteProbe(raw: string): RemoteProbe {
  const marker = 'NERVLET_PROBE_V1\n'; const offset = raw.lastIndexOf(marker);
  if (offset < 0) throw new Error('无法识别远端系统');
  const parts = raw.slice(offset + marker.length).trimEnd().split('\n');
  const home = parts[0];
  if (parts.length !== 3 || !home || home[0] !== '/' || /[\r\n\0]/.test(home)) throw new Error('远端用户目录无效');
  return { home, platform: remotePlatform(parts[1].trim(), parts[2].trim()) };
}
export function selectRemoteTarget(manifest: RemoteManifest, platform: string): RemoteTarget {
  if (!manifest || manifest.format !== 1 || typeof manifest.version !== 'string' ||
    !/^[0-9A-Za-z._-]{1,80}$/.test(manifest.version) || !Array.isArray(manifest.targets)) throw new Error('远端发布清单无效');
  const platforms: string[] = [];
  manifest.targets.forEach((item: RemoteTarget) => {
    if (!item || typeof item.platform !== 'string' || platforms.indexOf(item.platform) >= 0 ||
      typeof item.sha256 !== 'string' || !/^[a-f0-9]{64}$/.test(item.sha256) ||
      typeof item.asset !== 'string' || !/^remote\/[A-Za-z0-9._-]+\.tar\.gz$/.test(item.asset) ||
      !Number.isSafeInteger(item.size) || item.size <= 0 || item.size > 250 * 1024 * 1024)
      throw new Error('远端组件校验信息无效');
    platforms.push(item.platform);
  });
  const target = manifest.targets.find((item: RemoteTarget) => item.platform === platform);
  if (!target) throw new Error('此安装包没有包含 ' + platform + ' 运行组件');
  return target;
}
export function remoteVersionDirectory(base: string, version: string, target: RemoteTarget): string {
  return base + '/versions/' + version + '-' + target.platform + '-' + target.sha256.slice(0,12);
}
function remoteInstallationCheck(destination: string, sha256: string): string {
  return 'test -x ' + remoteShellQuote(destination + '/bin/node') +
    ' && test -f ' + remoteShellQuote(destination + '/remote/src/cli.mjs') +
    ' && test -f ' + remoteShellQuote(destination + '/.ready') +
    ' && test "$(cat ' + remoteShellQuote(destination + '/.ready') + ' 2>/dev/null)" = ' + remoteShellQuote(sha256);
}
/** Validate the cached installation inside the bridge SSH channel, without an extra handshake. */
export function remoteBridgeCommand(destination: string, base: string, sha256: string): string {
  return remoteExecCommand('if ' + remoteInstallationCheck(destination, sha256) + '; then exec ' +
    remoteShellQuote(destination + '/bin/node') + ' ' + remoteShellQuote(destination + '/remote/src/cli.mjs') +
    ' bridge --data-dir ' + remoteShellQuote(base + '/data') + '; else printf \'%s\\n\' ' +
    remoteShellQuote(REMOTE_INSTALLATION_MISSING_SENTINEL) + ' >&2; exit ' + REMOTE_INSTALLATION_MISSING_EXIT_CODE + '; fi');
}
export function remoteInstallScript(destination: string, archive: string, stage: string, sha256: string, version: string): string {
  const qArchive = remoteShellQuote(archive), qStage = remoteShellQuote(stage), qDest = remoteShellQuote(destination);
  const qLock = remoteShellQuote(destination + '.install-lock'), qPrevious = remoteShellQuote(stage + '.previous');
  const cleanup = 'rm -rf ' + qStage + '; rm -f ' + qArchive + '; rmdir ' + qLock + ' 2>/dev/null || true';
  return 'set -eu; umask 077; ' +
    'if ! mkdir ' + qLock + ' 2>/dev/null; then rm -f ' + qArchive + '; echo "另一个客户端正在安装此组件，请稍后重试" >&2; exit 75; fi; ' +
    'trap ' + remoteShellQuote(cleanup) + ' EXIT; trap "exit 129" HUP; trap "exit 130" INT; trap "exit 143" TERM; ' +
    'if command -v sha256sum >/dev/null 2>&1; then actual=$(sha256sum < ' + qArchive + '); ' +
    'elif command -v shasum >/dev/null 2>&1; then actual=$(shasum -a 256 < ' + qArchive + '); ' +
    'else echo "缺少 SHA256 校验工具" >&2; exit 1; fi; ' +
    'set -- $actual; test "$1" = ' + remoteShellQuote(sha256) + '; ' +
    'mkdir ' + qStage + '; tar -xzf ' + qArchive + ' -C ' + qStage + '; ' +
    'test -x ' + remoteShellQuote(stage + '/bin/node') + '; test -f ' + remoteShellQuote(stage + '/remote/src/cli.mjs') + '; ' +
    'actualVersion=$(' + remoteShellQuote(stage + '/bin/node') + ' ' + remoteShellQuote(stage + '/remote/src/cli.mjs') + ' --version); ' +
    'test "$actualVersion" = ' + remoteShellQuote(version) + '; ' +
    'printf %s ' + remoteShellQuote(sha256) + ' > ' + remoteShellQuote(stage + '/.ready') + '; ' +
    // Keep an incomplete old tree: existing processes may still hold files from it.
    // The per-content lock covers quarantine and publication; shared data is outside these paths.
    'if ' + remoteInstallationCheck(destination, sha256) + '; then :; else ' +
    'if test -e ' + qDest + '; then test ! -e ' + qPrevious + '; mv ' + qDest + ' ' + qPrevious + '; fi; ' +
    'if ! mv ' + qStage + ' ' + qDest + '; then ' +
    'if test -e ' + qPrevious + ' && ! test -e ' + qDest + '; then mv ' + qPrevious + ' ' + qDest + '; fi; exit 1; fi; fi';
}
/** Release assets travel with the signed HAP; hash verification precedes extraction. */
export class RemoteBootstrap {
  private context: common.UIAbilityContext;
  private factory: RemoteChannelFactory;
  private progress: (message: string) => void;
  private cache?: RemoteInstallationCache;
  private timing?: (stage: string, elapsedMs: number) => void;
  private manifestPromise?: Promise<RemoteManifest>;
  constructor(context: common.UIAbilityContext, factory: RemoteChannelFactory, progress: (message: string) => void,
    cache?: RemoteInstallationCache, timing?: (stage: string, elapsedMs: number) => void) {
    this.context = context; this.factory = factory; this.progress = progress; this.cache = cache; this.timing = timing;
  }
  private async timed<T>(stage: string, operation: () => Promise<T>): Promise<T> {
    const started = Date.now();
    try { return await operation(); }
    finally { try { this.timing?.(stage, Math.max(0, Date.now() - started)); } catch (_) { /* Diagnostics never block a connection. */ } }
  }
  private manifest(): Promise<RemoteManifest> {
    if (!this.manifestPromise) this.manifestPromise = this.timed('manifest', async (): Promise<RemoteManifest> => {
      let manifest: RemoteManifest;
      try {
        manifest = JSON.parse(new util.TextDecoder().decodeToString(
          await this.context.resourceManager.getRawFileContent('remote/manifest.json'))) as RemoteManifest;
      } catch (_) { throw new Error('此安装包缺少远端运行组件，请使用包含 Agent 组件的完整构建'); }
      if (!manifest || !Array.isArray(manifest.targets) || manifest.targets.length === 0) throw new Error('远端发布清单无效');
      selectRemoteTarget(manifest, manifest.targets[0]?.platform ?? '');
      return manifest;
    });
    return this.manifestPromise;
  }
  private installation(host: HostProfile, probe: RemoteProbe, manifest: RemoteManifest, target: RemoteTarget): RemoteInstallation {
    const base = probe.home + '/.nervlet/remote';
    const record: CachedRemoteInstallation = { key: remoteInstallationKey(host), home: probe.home, platform: probe.platform,
      version: manifest.version, sha256: target.sha256, verifiedAt: Date.now() };
    return { version: manifest.version, command: remoteBridgeCommand(remoteVersionDirectory(base, manifest.version, target), base, target.sha256),
      cacheRecord: record };
  }
  async cached(host: HostProfile): Promise<RemoteInstallation | undefined> {
    const manifest = await this.manifest();
    let record: CachedRemoteInstallation | undefined;
    try { record = this.cache?.get(host); } catch (_) { return undefined; }
    if (!record || record.key !== remoteInstallationKey(host) || record.version !== manifest.version ||
      typeof record.home !== 'string' || record.home[0] !== '/' || /[\u0000-\u001f\u007f-\u009f]/.test(record.home)) return undefined;
    const target = manifest.targets.find((item: RemoteTarget) => item.platform === record?.platform);
    if (!target || record.sha256 !== target.sha256) return undefined;
    return this.installation(host, { home: record.home, platform: record.platform }, manifest, target);
  }
  /** Call only after the expected daemon version has completed its authenticated hello. */
  remember(host: HostProfile, installation: RemoteInstallation): void {
    if (!installation.cacheRecord || installation.cacheRecord.key !== remoteInstallationKey(host)) return;
    try { this.cache?.put(host, installation.cacheRecord); } catch (_) { /* The next connection may use the full path. */ }
  }
  invalidate(host: HostProfile): void {
    try { this.cache?.remove(host); } catch (_) { /* Explicit bridge verification remains mandatory. */ }
  }
  private async bounded(channel: RemoteDataChannel, operation: Promise<RemoteExecResult>, milliseconds: number): Promise<RemoteExecResult> {
    let timer = -1;
    try {
      return await Promise.race<RemoteExecResult>([operation, new Promise<RemoteExecResult>((_resolve, reject) => {
        timer = setTimeout(() => { reject(new Error('准备远端环境超时，请重试')); channel.close(); }, milliseconds);
      })]);
    } finally { if (timer !== -1) clearTimeout(timer); }
  }
  private async finishCommand(channel: RemoteDataChannel): Promise<RemoteExecResult> {
    await channel.finishInput(); return await channel.done;
  }
  private async exec(host: HostProfile, command: string): Promise<RemoteExecResult> {
    const channel = this.factory((): void => {});
    try {
      await channel.open(host, remoteExecCommand(command)); await channel.ready;
      return await this.bounded(channel, this.finishCommand(channel), 120000);
    } finally { channel.close(); }
  }
  private async checked(host: HostProfile, command: string): Promise<string> {
    const result = await this.exec(host, command);
    if (result.exitCode !== 0) throw new Error('远端环境准备失败：' + (result.stderr.trim() || '退出码 ' + result.exitCode).slice(0,600));
    return result.stdout.trim();
  }
  private async transfer(channel: RemoteDataChannel, bytes: Uint8Array): Promise<RemoteExecResult> {
    await channel.sendBytes(bytes); await channel.finishInput(); return await channel.done;
  }
  async prepare(host: HostProfile): Promise<RemoteInstallation> {
    const manifest = await this.manifest();
    this.progress('正在检查远端环境');
    const raw = await this.timed('probe', (): Promise<string> => this.checked(host,
      "printf '\\nNERVLET_PROBE_V1\\n%s\\n' \"$HOME\"; uname -s; uname -m"));
    const probe = parseRemoteProbe(raw); const target = selectRemoteTarget(manifest, probe.platform);
    const base = probe.home + '/.nervlet/remote';
    const destination = remoteVersionDirectory(base, manifest.version, target);
    const installed = await this.timed('marker', (): Promise<string> => this.checked(host,
      'if ' + remoteInstallationCheck(destination, target.sha256) + '; then printf %s ' + remoteShellQuote(target.sha256) + '; fi'));
    if (installed !== target.sha256) {
      this.progress('正在准备远端组件');
      const bytes = await this.timed('asset', (): Promise<Uint8Array> => this.context.resourceManager.getRawFileContent(target.asset));
      if (bytes.length !== target.size) throw new Error('远端组件大小与清单不符，请重新安装 App');
      const token = Date.now().toString(36) + '-' + Math.floor(Math.random() * 100000000).toString(36);
      const archive = base + '/incoming/' + token + '.tar.gz', stage = destination + '.staging-' + token;
      await this.timed('directories', (): Promise<string> => this.checked(host, 'umask 077; mkdir -p ' +
        remoteShellQuote(base + '/incoming') + ' ' + remoteShellQuote(base + '/versions')));
      const upload = this.factory((): void => {});
      let ownsArchive = false;
      try {
        const result = await this.timed('upload', async (): Promise<RemoteExecResult> => {
          await upload.open(host, '', archive); await upload.ready; ownsArchive = true;
          this.progress('正在传输远端组件');
          return await this.bounded(upload, this.transfer(upload, bytes), 600000);
        });
        if (result.exitCode !== 0) throw new Error('上传组件失败，请重试');
        this.progress('正在校验并安装组件');
        await this.timed('install', (): Promise<string> => this.checked(host,
          remoteInstallScript(destination, archive, stage, target.sha256, manifest.version)));
      } catch (error) {
        upload.close();
        if (ownsArchive) {
          try { await this.timed('cleanup', (): Promise<string> => this.checked(host, 'rm -f ' + remoteShellQuote(archive))); }
          catch (_) { /* preserve the original failure */ }
        }
        throw new Error((error as Error).message);
      } finally { upload.close(); }
    }
    this.progress('正在启动 Agent');
    return this.installation(host, probe, manifest, target);
  }
}
