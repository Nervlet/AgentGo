import { localized } from '../../shared/i18n/Localization';
import { RemoteUploadStore } from './RemoteUploadStore';
import { REMOTE_ENVIRONMENT, remoteAppDirectory } from '../../shared/model/RuntimeEnvironment';
import { common } from '@kit.AbilityKit';
import { util } from '@kit.ArkTS';
import { fileIo as fs } from '@kit.CoreFileKit';
import { RemoteRuntimeCache, RemoteRuntimeFile } from './RemoteRuntimeCache';
import { HostProfile } from '../ssh/HostProfile';
import { SshExecChannel, SshExecResult } from '../ssh/SshExecChannel';
import { CachedRemoteInstallation, RemoteInstallationCache, remoteInstallationKey } from './RemoteInstallationCache';
export interface RemoteTarget { platform: string; asset: string; sha256: string; size: number; urls: string[]; }
export interface RemoteManifest { format: number; version: string; releaseTag: string; targets: RemoteTarget[]; }
export interface RemoteInstallation { version: string; sha256: string; command: string; cacheRecord?: CachedRemoteInstallation; }
export const REMOTE_INSTALLATION_MISSING_SENTINEL: string = 'NERVLET_INSTALLATION_MISSING_V1';
export const REMOTE_INSTALLATION_MISSING_EXIT_CODE: number = 72;
export interface RemoteProbe { home: string; platform: string; }
export type RemoteChannelFactory = (onData: (data: string) => void) => SshExecChannel;
export function remoteShellQuote(value: string): string {
  if (value.indexOf('\0') >= 0) throw new Error(localized($r('app.string.agent_invalid_remote_path_284')));
  return "'" + value.replace(/'/g, "'\"'\"'") + "'";
}
/** The SSH login shell may be fish; bootstrap scripts explicitly use POSIX sh. */
export function remoteExecCommand(script: string): string { return '/bin/sh -c ' + remoteShellQuote(script); }
export function remotePlatform(system: string, architecture: string): string {
  if (system === 'Darwin' && architecture === 'arm64') return 'darwin-arm64';
  if (system === 'Linux' && architecture === 'x86_64') return 'linux-x64';
  if (system === 'Linux' && (architecture === 'aarch64' || architecture === 'arm64')) return 'linux-arm64';
  throw new Error(localized($r('app.string.agent_unsupported_platform'), system, architecture));
}
export function parseRemoteProbe(raw: string): RemoteProbe {
  const marker = 'NERVLET_PROBE_V1\n'; const offset = raw.lastIndexOf(marker);
  if (offset < 0) throw new Error(localized($r('app.string.agent_could_not_identify_the_remote_system_286')));
  const parts = raw.slice(offset + marker.length).trimEnd().split('\n');
  const home = parts[0];
  if (parts.length !== 3 || !home || home[0] !== '/' || /[\r\n\0]/.test(home)) throw new Error(localized($r('app.string.agent_invalid_remote_home_directory_287')));
  return { home, platform: remotePlatform(parts[1].trim(), parts[2].trim()) };
}
export function selectRemoteTarget(manifest: RemoteManifest, platform: string): RemoteTarget {
  if (!manifest || manifest.format !== 2 || typeof manifest.version !== 'string' ||
    !/^[0-9A-Za-z._-]{1,80}$/.test(manifest.version) || !/^runtime-[a-f0-9]{64}$/.test(manifest.releaseTag) ||
    !Array.isArray(manifest.targets)) throw new Error(localized($r('app.string.agent_invalid_remote_release_manifest_288')));
  const platforms: string[] = [];
  manifest.targets.forEach((item: RemoteTarget) => {
    if (!item || typeof item.platform !== 'string' || platforms.indexOf(item.platform) >= 0 ||
      typeof item.sha256 !== 'string' || !/^[a-f0-9]{64}$/.test(item.sha256) ||
      typeof item.asset !== 'string' || !/^remote\/[A-Za-z0-9._-]+\.tar\.gz$/.test(item.asset) ||
      !Number.isSafeInteger(item.size) || item.size <= 0 || item.size > 250 * 1024 * 1024 ||
      !Array.isArray(item.urls) || item.urls.length < 1 || item.urls.length > 2)
      throw new Error(localized($r('app.string.agent_invalid_remote_component_checksum_information_289')));
    const filename = item.asset.slice(7);
    const github = item.urls[item.urls.length - 1];
    const githubMatch = /^https:\/\/github\.com\/Nervlet\/AgentGo-runtime\/releases\/download\/(prerelease|v(?:0|[1-9]\d*)\.(?:0|[1-9]\d*)\.(?:0|[1-9]\d*))\/[A-Za-z0-9._-]+\.tar\.gz$/.exec(github);
    if (!githubMatch || github.slice(github.lastIndexOf('/') + 1) !== filename ||
      (REMOTE_ENVIRONMENT === 'dev' ? githubMatch[1] !== 'prerelease' : githubMatch[1] === 'prerelease') ||
      (item.urls.length === 2 && (item.urls[0] !== 'https://cnb.cool/Nervlet.AgentGo/remote-runtime/-/releases/download/' + githubMatch[1] + '/' + filename)))
      throw new Error(localized($r('app.string.agent_invalid_remote_component_download_source_290')));
    platforms.push(item.platform);
  });
  const target = manifest.targets.find((item: RemoteTarget) => item.platform === platform);
  if (!target) throw new Error(localized($r('app.string.agent_missing_platform_runtime'), platform));
  return target;
}
export function remoteVersionDirectory(base: string, version: string, target: RemoteTarget): string {
  return base + '/versions/' + version + '-' + target.platform + '-' + target.sha256.slice(0,12);
}
function remoteInstallationCheck(destination: string, sha256: string): string {
  return 'test -x ' + remoteShellQuote(destination + '/bin/node') +
    ' && test -f ' + remoteShellQuote(destination + '/packages/remote/src/cli.mjs') +
    ' && test -f ' + remoteShellQuote(destination + '/.ready') +
    ' && test "$(cat ' + remoteShellQuote(destination + '/.ready') + ' 2>/dev/null)" = ' + remoteShellQuote(sha256);
}
/** Validate the cached installation inside the bridge SSH channel, without an extra handshake. */
export function remoteBridgeCommand(destination: string, base: string, sha256: string): string {
  return remoteExecCommand('if ' + remoteInstallationCheck(destination, sha256) + '; then exec ' +
    remoteShellQuote(destination + '/bin/node') + ' ' + remoteShellQuote(destination + '/packages/remote/src/cli.mjs') +
    ' bridge --environment ' + REMOTE_ENVIRONMENT + ' --data-dir ' + remoteShellQuote(base + '/data') + '; else printf \'%s\\n\' ' +
    remoteShellQuote(REMOTE_INSTALLATION_MISSING_SENTINEL) + ' >&2; exit ' + REMOTE_INSTALLATION_MISSING_EXIT_CODE + '; fi');
}
export function remoteInstallScript(destination: string, archive: string, stage: string, sha256: string, version: string): string {
  const qArchive = remoteShellQuote(archive), qStage = remoteShellQuote(stage), qDest = remoteShellQuote(destination);
  const qLock = remoteShellQuote(destination + '.install-lock'), qPrevious = remoteShellQuote(stage + '.previous');
  const cleanup = 'rm -rf ' + qStage + '; rmdir ' + qLock + ' 2>/dev/null || true';
  return 'set -eu; umask 077; ' +
    'if ! mkdir ' + qLock + " 2>/dev/null; then echo \"Another client is installing this component. Try again later.\" >&2; exit 75; fi; " +
    'trap ' + remoteShellQuote(cleanup) + ' EXIT; trap "exit 129" HUP; trap "exit 130" INT; trap "exit 143" TERM; ' +
    'if command -v sha256sum >/dev/null 2>&1; then actual=$(sha256sum < ' + qArchive + '); ' +
    'elif command -v shasum >/dev/null 2>&1; then actual=$(shasum -a 256 < ' + qArchive + '); ' +
    "else echo \"No SHA256 verification tool found\" >&2; exit 1; fi; " +
    'set -- $actual; if test "$1" != ' + remoteShellQuote(sha256) + '; then rm -f ' + qArchive + "; echo \"Component verification failed. Reconnect to transfer it again.\" >&2; exit 74; fi; " +
    'mkdir ' + qStage + '; tar -xzf ' + qArchive + ' -C ' + qStage + '; ' +
    'test -x ' + remoteShellQuote(stage + '/bin/node') + '; test -f ' + remoteShellQuote(stage + '/packages/remote/src/cli.mjs') + '; ' +
    'actualVersion=$(' + remoteShellQuote(stage + '/bin/node') + ' ' + remoteShellQuote(stage + '/packages/remote/src/cli.mjs') + ' --version); ' +
    'test "$actualVersion" = ' + remoteShellQuote(version) + '; ' +
    'printf %s ' + remoteShellQuote(sha256) + ' > ' + remoteShellQuote(stage + '/.ready') + '; ' +
    // Keep an incomplete old tree: existing processes may still hold files from it.
    // The per-content lock covers quarantine and publication; shared data is outside these paths.
    'if ' + remoteInstallationCheck(destination, sha256) + '; then :; else ' +
    'if test -e ' + qDest + '; then test ! -e ' + qPrevious + '; mv ' + qDest + ' ' + qPrevious + '; fi; ' +
    'if ! mv ' + qStage + ' ' + qDest + '; then ' +
    'if test -e ' + qPrevious + ' && ! test -e ' + qDest + '; then mv ' + qPrevious + ' ' + qDest + '; fi; exit 1; fi; fi; ' +
    'rm -f ' + qArchive;
}

/** Only the random, app-owned partial path may be resumed or removed when empty. */
export function remoteUploadProbe(base: string, archive: string): string {
  const q = remoteShellQuote(archive);
  return 'set -eu; umask 077; mkdir -p ' + remoteShellQuote(base + '/incoming') + ' ' + remoteShellQuote(base + '/versions') + '; ' +
    'if test -L ' + q + ' || { test -e ' + q + ' && ! test -f ' + q + "; }; then echo \"Unexpected resume file type\" >&2; exit 73; fi; " +
    'size=0; if test -f ' + q + '; then size=$(wc -c < ' + q + '); if test "$size" -eq 0; then rm -f ' + q + '; fi; fi; ' +
    'printf "\\nNERVLET_UPLOAD_V1\\n%s\\n" "$size"';
}
/** Bootstrap uses system tools; it cannot depend on the proxy/runtime it is installing. */
export function remoteDownloadScript(base: string, archive: string, target: RemoteTarget): string {
  const file = remoteShellQuote(archive);
  const verify = 'test -f ' + file + ' && test "$(wc -c < ' + file + ' | tr -d \' \\n\')" = ' + target.size +
    ' && { if command -v sha256sum >/dev/null 2>&1; then actual=$(sha256sum < ' + file + '); ' +
    'elif command -v shasum >/dev/null 2>&1; then actual=$(shasum -a 256 < ' + file + '); else return 1; fi; ' +
    'set -- $actual; test "$1" = ' + remoteShellQuote(target.sha256) + '; }';
  const attempts = target.urls.map((address: string): string => {
    const source = remoteShellQuote(address);
    return 'rm -f ' + file + '; (ulimit -f ' + Math.ceil(target.size / 512) + ' || exit 1; if command -v curl >/dev/null 2>&1; then ' +
      'curl --silent --show-error --fail --location --proto =https --proto-redir =https --max-redirs 5 ' +
      '--connect-timeout 8 --max-time 45 --max-filesize ' + target.size + ' --output ' + file + ' ' + source + ' >/dev/null 2>&1; ' +
      'elif command -v wget >/dev/null 2>&1; then ' +
      'limiter=""; command -v timeout >/dev/null 2>&1 && limiter=timeout; ' +
      'if test -n "$limiter"; then timeout 45 wget --quiet --https-only --timeout=8 --tries=1 --max-redirect=5 -O ' + file + ' ' + source + '; fi; fi) >/dev/null 2>&1; ' +
      'if verify; then ready=1; printf "\\nNERVLET_DOWNLOAD_V2\\nready\\n"; exit 0; fi; ';
  }).join('');
  return 'umask 077; mkdir -p ' + remoteShellQuote(base + '/incoming') + ' ' + remoteShellQuote(base + '/versions') + ' || exit 1; ' +
    'if test -e ' + file + ' || test -L ' + file + "; then echo \"Temporary download path already exists\" >&2; exit 73; fi; " +
    'ready=0; trap ' + remoteShellQuote('if test "$ready" != 1; then rm -f ' + file + '; fi') + ' EXIT; ' +
    'trap "exit 129" HUP; trap "exit 130" INT; trap "exit 143" TERM; verify() { ' + verify + '; }; ' +
    attempts + 'printf "\\nNERVLET_DOWNLOAD_V2\\nunavailable\\n"';
}
export function parseRemoteUploadOffset(raw: string, total: number): number {
  const marker = 'NERVLET_UPLOAD_V1\n'; const index = raw.lastIndexOf(marker);
  const value = index < 0 ? '' : raw.slice(index + marker.length).trim();
  if (!/^\d+$/.test(value)) throw new Error(localized($r('app.string.agent_could_not_confirm_the_remote_resume_offset_298')));
  const offset = Number(value);
  if (!Number.isSafeInteger(offset) || offset < 0 || offset > total) throw new Error(localized($r('app.string.agent_unexpected_remote_resume_file_size_299')));
  return offset;
}
export function remoteUploadProgress(sent: number, total: number, offset: number, elapsedMs: number): string {
  const confirmed = Math.max(offset, Math.min(total, Number.isFinite(sent) ? sent : offset));
  const percent = Math.floor(confirmed * 100 / total);
  const speed = elapsedMs >= 1000 ? Math.max(0, confirmed - offset) * 1000 / elapsedMs : 0;
  const amount = (confirmed / 1048576).toFixed(1) + ' / ' + (total / 1048576).toFixed(1) + ' MB';
  const rate = speed >= 1048576 ? (speed / 1048576).toFixed(1) + ' MB/s' : Math.round(speed / 1024) + ' KB/s';
  const remaining = speed > 0 ? Math.ceil((total - confirmed) / speed) : 0;
  const eta = remaining >= 60 ? localized($r('app.string.agent_minutes_seconds'), Math.floor(remaining / 60), remaining % 60) : localized($r('app.string.agent_seconds'), remaining);
  return localized($r('app.string.agent_upload_progress'), percent, amount,
    speed > 0 ? localized($r('app.string.agent_speed_eta'), rate, eta) : (offset > 0 ? localized($r('app.string.agent_resuming_transfer_304')) : localized($r('app.string.agent_calculating_transfer_speed_305'))));
}

/** The signed HAP pins hashes and sources. Servers download first; the phone relays from disk if needed. */
export class RemoteBootstrap {
  private context: common.UIAbilityContext;
  private factory: RemoteChannelFactory;
  private progress: (message: string) => void;
  private cache?: RemoteInstallationCache;
  private timing?: (stage: string, elapsedMs: number) => void;
  private manifestPromise?: Promise<RemoteManifest>;
  private uploads: RemoteUploadStore;
  private assets: RemoteRuntimeCache;
  private cancelled: () => boolean;
  private resumeScope: string;
  constructor(context: common.UIAbilityContext, factory: RemoteChannelFactory, progress: (message: string) => void,
    cache?: RemoteInstallationCache, timing?: (stage: string, elapsedMs: number) => void,
    cancelled: () => boolean = (): boolean => false, resumeScope: string = '') {
    this.context = context; this.factory = factory; this.progress = progress; this.cache = cache; this.timing = timing;
    this.uploads = new RemoteUploadStore(context); this.cancelled = cancelled; this.resumeScope = resumeScope;
    this.assets = new RemoteRuntimeCache(context, cancelled, progress);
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
      } catch (_) { throw new Error(localized($r('app.string.agent_this_package_is_missing_the_remote_runtime_manifest_use_306'))); }
      if (!manifest || !Array.isArray(manifest.targets) || manifest.targets.length === 0) throw new Error(localized($r('app.string.agent_invalid_remote_release_manifest_288')));
      selectRemoteTarget(manifest, manifest.targets[0]?.platform ?? '');
      return manifest;
    });
    return this.manifestPromise;
  }
  private installation(host: HostProfile, probe: RemoteProbe, manifest: RemoteManifest, target: RemoteTarget): RemoteInstallation {
    const base = remoteAppDirectory(probe.home) + '/remote';
    const record: CachedRemoteInstallation = { key: remoteInstallationKey(host), home: probe.home, platform: probe.platform,
      version: manifest.version, sha256: target.sha256, verifiedAt: Date.now() };
    return { version: manifest.version, sha256: target.sha256, command: remoteBridgeCommand(remoteVersionDirectory(base, manifest.version, target), base, target.sha256),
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
  /** Call only after the expected daemon version and archive digest pass authenticated hello. */
  remember(host: HostProfile, installation: RemoteInstallation): void {
    if (!installation.cacheRecord || installation.cacheRecord.key !== remoteInstallationKey(host)) return;
    try { this.cache?.put(host, installation.cacheRecord); } catch (_) { /* The next connection may use the full path. */ }
  }
  invalidate(host: HostProfile): void {
    try { this.cache?.remove(host); } catch (_) { /* Explicit bridge verification remains mandatory. */ }
  }
  private assertActive(): void {
    if (this.cancelled()) throw new Error(localized($r('app.string.agent_connection_paused_it_will_continue_when_you_return_to_307')));
  }
  private async bounded<T>(operation: () => Promise<T>, milliseconds: number, channel?: SshExecChannel): Promise<T> {
    this.assertActive();
    let timer = -1;
    try {
      const value = await Promise.race<T>([Promise.resolve().then(operation), new Promise<T>((_resolve, reject) => {
        timer = setTimeout(() => { reject(new Error(localized($r('app.string.agent_remote_setup_timed_out_it_will_continue_after_reconnecting_308')))); channel?.close(); }, milliseconds);
      })]);
      this.assertActive(); return value;
    } finally { if (timer !== -1) clearTimeout(timer); }
  }
  private async exec(host: HostProfile, command: string): Promise<SshExecResult> {
    this.assertActive();
    const channel = this.factory((): void => {});
    try {
      return await this.bounded(async (): Promise<SshExecResult> => {
        await channel.open(host, remoteExecCommand(command)); this.assertActive();
        await channel.ready; this.assertActive();
        await channel.finishInput(); return await channel.done;
      }, 120000, channel);
    } finally { channel.close(); }
  }
  private async checked(host: HostProfile, command: string): Promise<string> {
    const result = await this.exec(host, command);
    if (result.exitCode !== 0) throw new Error(localized($r('app.string.agent_setup_failed_detail'), (result.stderr.trim() || localized($r('app.string.agent_exit_code'), result.exitCode)).slice(0,600)));
    return result.stdout.trim();
  }
  private async transfer(channel: SshExecChannel, path: string, offset: number, total: number): Promise<SshExecResult> {
    const file = fs.openSync(path, fs.OpenMode.READ_ONLY);
    const buffer = new ArrayBuffer(64 * 1024);
    try {
      let position = offset;
      while (position < total) {
        this.assertActive();
        const length = fs.readSync(file.fd, buffer, { offset: position, length: Math.min(buffer.byteLength, total - position) });
        if (length <= 0) throw new Error(localized($r('app.string.agent_the_phone_runtime_cache_is_incomplete_try_again_311')));
        await channel.sendBytes(new Uint8Array(buffer, 0, length)); position += length;
      }
    } finally { fs.closeSync(file); }
    this.assertActive(); await channel.finishInput(); return await channel.done;
  }
  private async relay(host: HostProfile, base: string, archive: string, target: RemoteTarget): Promise<void> {
    this.progress(localized($r('app.string.agent_server_download_failed_preparing_transfer_through_the_phone_cache_312')));
    const offsetRaw = await this.timed('directories', (): Promise<string> => this.checked(host, remoteUploadProbe(base, archive)));
    const offset = parseRemoteUploadOffset(offsetRaw, target.size);
    if (offset === target.size) return;
    const upload = this.factory((): void => {});
    let progressTimer: number = -1;
    let asset: RemoteRuntimeFile | undefined;
    try {
      asset = await this.timed('asset', (): Promise<RemoteRuntimeFile> => this.assets.acquire(target));
      this.assertActive();
      const result = await this.timed('upload', (): Promise<SshExecResult> => this.bounded(async (): Promise<SshExecResult> => {
        this.progress(offset > 0 ? localized($r('app.string.agent_resuming_component_transfer_313')) : localized($r('app.string.agent_connecting_component_transfer_channel_314')));
        await upload.open(host, '', archive, offset); this.assertActive();
        await upload.ready; this.assertActive();
        const started = Date.now();
        const report = (): void => {
          if (this.cancelled()) return;
          this.progress(remoteUploadProgress(Math.max(offset, upload.bytesTransferred), target.size, offset, Date.now() - started));
        };
        report(); progressTimer = setInterval(report, 500);
        return await this.transfer(upload, asset!.path, offset, target.size);
      }, 600000, upload));
      if (result.exitCode !== 0) throw new Error(localized($r('app.string.agent_component_upload_failed_it_will_resume_after_reconnecting_315')));
    } finally {
      if (progressTimer !== -1) clearInterval(progressTimer);
      // Preserve the acknowledged partial archive, but release the phone cache pin.
      upload.close(); asset?.release();
    }
  }
  async prepare(host: HostProfile): Promise<RemoteInstallation> {
    this.assertActive();
    const manifest = await this.manifest(); this.assertActive();
    this.progress(localized($r('app.string.agent_checking_remote_environment_316')));
    const raw = await this.timed('probe', (): Promise<string> => this.checked(host,
      "printf '\\nNERVLET_PROBE_V1\\n%s\\n' \"$HOME\"; uname -s; uname -m"));
    const probe = parseRemoteProbe(raw); const target = selectRemoteTarget(manifest, probe.platform);
    const base = remoteAppDirectory(probe.home) + '/remote';
    const destination = remoteVersionDirectory(base, manifest.version, target);
    const transferKey = JSON.stringify([REMOTE_ENVIRONMENT, remoteInstallationKey(host), target.sha256, this.resumeScope]);
    const installed = await this.timed('marker', (): Promise<string> => this.checked(host,
      'if ' + remoteInstallationCheck(destination, target.sha256) + '; then printf %s ' + remoteShellQuote(target.sha256) + '; fi'));
    if (installed !== target.sha256) {
      this.progress(localized($r('app.string.agent_downloading_remote_components_on_the_server_317')));
      const token = this.uploads.token(transferKey);
      let archive = base + '/incoming/' + token + '.tar.gz';
      const directArchive = base + '/incoming/download-' + util.generateRandomUUID(true) + '.tar.gz';
      const downloaded = await this.timed('download', (): Promise<string> => this.checked(host,
        remoteDownloadScript(base, directArchive, target)));
      this.assertActive();
      if (downloaded.endsWith('NERVLET_DOWNLOAD_V2\nready')) archive = directArchive;
      else if (!downloaded.endsWith('NERVLET_DOWNLOAD_V2\nunavailable')) throw new Error(localized($r('app.string.agent_could_not_confirm_server_download_results_reconnect_318')));
      const stage = destination + '.staging-' + util.generateRandomUUID(true);
      if (archive !== directArchive) await this.relay(host, base, archive, target);
      this.assertActive();
      this.progress(localized($r('app.string.agent_verifying_and_installing_components_319')));
      await this.timed('install', (): Promise<string> => this.checked(host,
        remoteInstallScript(destination, archive, stage, target.sha256, manifest.version)));
    }
    this.assertActive(); this.uploads.forget(transferKey);
    this.progress(localized($r('app.string.agent_starting_agent_320')));
    return this.installation(host, probe, manifest, target);
  }
}
