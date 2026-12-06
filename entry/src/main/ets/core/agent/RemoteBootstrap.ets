import { localized } from '../../shared/i18n/Localization';
import { RemoteUploadStore } from './RemoteUploadStore';
import { REMOTE_ENVIRONMENT, remoteAppDirectory, OPENHARMONY_FILES, OPENHARMONY_CACHE } from '../../shared/model/RuntimeEnvironment';
import { common } from '@kit.AbilityKit';
import { util } from '@kit.ArkTS';
import { fileIo as fs } from '@kit.CoreFileKit';
import { resourceManager } from '@kit.LocalizationKit';
import { HostProfile } from '../ssh/HostProfile';
import { SshExecChannel, SshExecResult } from '../ssh/SshExecChannel';
import { CachedRemoteInstallation, RemoteInstallationCache, remoteInstallationKey } from './RemoteInstallationCache';
import { compareRuntimeVersions, runtimeVersionParts } from './RemoteRuntimePolicy';
export interface RemoteTarget { platform: string; asset: string; sha256: string; size: number; }
export interface RemoteManifest { format: number; version: string; targets: RemoteTarget[]; }
export interface RemoteInstallation {
  version: string; sha256: string; command: string; cacheRecord?: CachedRemoteInstallation;
  probeOnly?: boolean; startCommand?: string; conflictingBuild?: boolean;
}
export const REMOTE_INSTALLATION_MISSING_SENTINEL: string = 'NERVLET_INSTALLATION_MISSING_V1';
export const REMOTE_INSTALLATION_MISSING_EXIT_CODE: number = 72;
export const REMOTE_SERVICE_MISSING_SENTINEL: string = 'AGENTGO_SERVICE_NOT_RUNNING_V1';
export const REMOTE_SERVICE_MISSING_EXIT_CODE: number = 73;
export interface RemoteProbe { home: string; platform: string; }
export type RemoteChannelFactory = (onData: (data: string) => void) => SshExecChannel;
export function remoteShellQuote(value: string): string {
  if (value.indexOf('\0') >= 0) throw new Error(localized($r('app.string.agent_invalid_remote_path_284')));
  return "'" + value.replace(/'/g, "'\"'\"'") + "'";
}
/** The SSH login shell may be fish; bootstrap scripts explicitly use POSIX sh. */
export function remoteExecCommand(script: string): string { return '/bin/sh -c ' + remoteShellQuote(script); }
const OPENHARMONY_TARGET: string = 'openharmony-arm64';
const OPENHARMONY_NODE: string = '"$HOME/.harmonybrew/bin/node"';
const OPENHARMONY_PATH: string = 'PATH="$HOME/.harmonybrew/bin:$PATH"';
const OPENHARMONY_NODE_CHECK: string = "if(process.platform!=='openharmony'||process.arch!=='arm64'||" +
  "Number(process.versions.node.split('.')[0])<26)process.exit(1);new(require('node:sqlite').DatabaseSync)(':memory:').close();";

export function remotePlatform(system: string, architecture: string): string {
  if (system === 'HarmonyOS' && (architecture === 'aarch64' || architecture === 'arm64')) return OPENHARMONY_TARGET;
  if (system === 'Darwin' && architecture === 'arm64') return 'darwin-arm64';
  if (system === 'Linux' && architecture === 'x86_64') return 'linux-x64';
  if (system === 'Linux' && (architecture === 'aarch64' || architecture === 'arm64')) return 'linux-arm64';
  throw new Error(localized($r('app.string.agent_unsupported_platform'), system, architecture));
}
/** Home, system, architecture (Apple silicon even under Rosetta), macOS or kernel version, Linux C library, then missing tools or `-`. */
export const REMOTE_PROBE_SCRIPT: string = "printf '\\nNERVLET_PROBE_V3\\n%s\\n' \"$HOME\"; s=$(uname -s); m=$(uname -m); " +
  'if test "$s" = Darwin && test "$(sysctl -n hw.optional.arm64 2>/dev/null)" = 1; then m=arm64; fi; printf \'%s\\n%s\\n\' "$s" "$m"; ' +
  'if test "$s" = Darwin; then sw_vers -productVersion 2>/dev/null || echo unknown; else uname -r; fi; ' +
  'if test "$s" = Linux; then getconf GNU_LIBC_VERSION 2>/dev/null || { ldd --version 2>&1 | grep -qi musl && echo musl; } || echo unknown; else echo -; fi; ' +
  'missing=; if test "$s" = HarmonyOS; then ' + OPENHARMONY_PATH + '; export PATH; ' +
  OPENHARMONY_NODE + ' -e ' + remoteShellQuote(OPENHARMONY_NODE_CHECK) + ' >/dev/null 2>&1 || missing="$missing hishell-node"; ' +
  'test -d ' + OPENHARMONY_FILES + ' && test -w ' + OPENHARMONY_FILES + ' && test -d ' + OPENHARMONY_CACHE +
  ' && test -w ' + OPENHARMONY_CACHE + ' || missing="$missing hishell-storage"; fi; ' +
  'command -v tar >/dev/null 2>&1 || missing="$missing tar"; ' +
  'if { test "$s" = Linux || test "$s" = HarmonyOS; }; then command -v xz >/dev/null 2>&1 || missing="$missing xz"; fi; ' +
  'command -v sha256sum >/dev/null 2>&1 || command -v shasum >/dev/null 2>&1 || missing="$missing sha256sum"; ' +
  'test -n "$missing" || missing=" -"; echo "${missing# }"';
function atLeast(value: string, major: number, minor: number): boolean {
  const match = /^(\d+)\.(\d+)/.exec(value);
  return !!match && (Number(match[1]) > major || (Number(match[1]) === major && Number(match[2]) >= minor));
}
/** Official Node 22 Linux builds need glibc 2.28 and kernel 4.18; the Go 1.26 helpers need macOS 12. */
function supportedLibc(value: string): boolean { return value.startsWith('glibc ') && atLeast(value.slice(6), 2, 28); }
export function parseRemoteProbe(raw: string, forInstallation: boolean = true): RemoteProbe {
  const marker = 'NERVLET_PROBE_V3\n'; const offset = raw.lastIndexOf(marker);
  if (offset < 0) throw new Error(localized($r('app.string.agent_could_not_identify_the_remote_system_286')));
  const parts = raw.slice(offset + marker.length).trimEnd().split('\n');
  const home = parts[0];
  if (parts.length !== 6 || !home || home[0] !== '/' || /[\r\n\0]/.test(home)) throw new Error(localized($r('app.string.agent_invalid_remote_home_directory_287')));
  const platform = remotePlatform(parts[1].trim(), parts[2].trim());
  const missing = parts[5].trim();
  if (platform === OPENHARMONY_TARGET) {
    const tools = missing.split(/\s+/);
    if (tools.includes('hishell-node')) throw new Error(localized($r('app.string.agent_hishell_native_node_required')));
    if (tools.includes('hishell-storage')) throw new Error(localized($r('app.string.agent_hishell_private_storage_required')));
  }
  if (!forInstallation) return { home, platform };
  const release = parts[3].trim();
  if (platform === 'darwin-arm64' && !atLeast(release + '.0', 12, 0)) throw new Error(localized($r('app.string.agent_unsupported_macos_version'), release));
  if (platform.startsWith('linux-') && !atLeast(release, 4, 18)) throw new Error(localized($r('app.string.agent_unsupported_linux_kernel'), release));
  const libc = parts[4].trim();
  if (platform.startsWith('linux-') && !supportedLibc(libc)) throw new Error(localized($r('app.string.agent_unsupported_linux_libc'), libc));
  if (missing !== '-') throw new Error(localized($r('app.string.agent_remote_missing_tools'), missing.split(/\s+/).join(', ')));
  return { home, platform };
}
export function selectRemoteTarget(manifest: RemoteManifest, platform: string): RemoteTarget {
  if (!manifest || manifest.format !== 3 || typeof manifest.version !== 'string' ||
    !runtimeVersionParts(manifest.version) || !Array.isArray(manifest.targets))
    throw new Error(localized($r('app.string.agent_invalid_remote_release_manifest_288')));
  const platforms: string[] = [];
  manifest.targets.forEach((item: RemoteTarget) => {
    if (!item || typeof item.platform !== 'string' || platforms.indexOf(item.platform) >= 0 ||
      typeof item.sha256 !== 'string' || !/^[a-f0-9]{64}$/.test(item.sha256) ||
      typeof item.asset !== 'string' || !/^remote\/nervlet-remote-[A-Za-z0-9.-]+-[a-f0-9]{12}\.tar\.xz$/.test(item.asset) ||
      !Number.isSafeInteger(item.size) || item.size <= 0 || item.size > 250 * 1024 * 1024)
      throw new Error(localized($r('app.string.agent_invalid_remote_component_checksum_information_289')));
    platforms.push(item.platform);
  });
  const target = manifest.targets.find((item: RemoteTarget) => item.platform === platform);
  if (!target) throw new Error(localized($r('app.string.agent_missing_platform_runtime'), platform));
  return target;
}
export function remoteVersionDirectory(base: string, version: string, target: RemoteTarget): string {
  return base + '/versions/' + version + '-' + target.platform + '-' + target.sha256.slice(0,12);
}
function remoteRuntimeBase(probe: RemoteProbe): string {
  return remoteAppDirectory(probe.platform === OPENHARMONY_TARGET ? OPENHARMONY_FILES : probe.home) + '/remote';
}
function runtimeNode(directory: string, platform: string): string {
  if (platform !== OPENHARMONY_TARGET) return remoteShellQuote(directory + '/bin/node');
  return 'env ' + OPENHARMONY_PATH + ' TMPDIR=' + remoteShellQuote(OPENHARMONY_CACHE) + ' ' + OPENHARMONY_NODE;
}
function runtimeFiles(directory: string, platform: string): string {
  const cli = remoteShellQuote(directory + '/packages/remote/src/cli.mjs');
  const node = remoteShellQuote(directory + '/bin/node');
  return (platform === OPENHARMONY_TARGET ? '' : 'test -x ' + node + ' && test ! -L ' + node + ' && ') +
    'test -f ' + cli + ' && test ! -L ' + cli;
}
function remoteInstallationCheck(destination: string, sha256: string, platform: string): string {
  return runtimeFiles(destination, platform) +
    ' && test -f ' + remoteShellQuote(destination + '/.ready') +
    ' && test "$(cat ' + remoteShellQuote(destination + '/.ready') + ' 2>/dev/null)" = ' + remoteShellQuote(sha256);
}
/** Validate the cached installation inside the bridge SSH channel, without an extra handshake. */
export function remoteBridgeCommand(destination: string, base: string, sha256: string, platform: string = ''): string {
  return remoteExecCommand('if ' + remoteInstallationCheck(destination, sha256, platform) + '; then exec ' +
    runtimeNode(destination, platform) + ' ' + remoteShellQuote(destination + '/packages/remote/src/cli.mjs') +
    ' bridge --environment ' + REMOTE_ENVIRONMENT + ' --data-dir ' + remoteShellQuote(base + '/data') + '; else printf \'%s\\n\' ' +
    remoteShellQuote(REMOTE_INSTALLATION_MISSING_SENTINEL) + ' >&2; exit ' + REMOTE_INSTALLATION_MISSING_EXIT_CODE + '; fi');
}
export interface DiscoveredRemoteRuntime { directory: string; version: string; sha256: string; }
export function remoteDiscoveryScript(base: string, platform: string): string {
  return 'printf "\\nAGENTGO_DISCOVERY_V1\\n"; for d in ' + remoteShellQuote(base + '/versions') + '/*-' + platform + '-*; do ' +
    'test -d "$d" && test ! -L "$d" && ' +
    (platform === OPENHARMONY_TARGET ? '' : 'test -x "$d/bin/node" && test ! -L "$d/bin/node" && ') +
    'test -f "$d/packages/remote/src/cli.mjs" && test -f "$d/.ready" && test ! -L "$d/.ready" || continue; ' +
    'h=$(head -c 65 "$d/.ready"); test "${#h}" -eq 64 || continue; case "$h" in *[!a-f0-9]*) continue;; esac; ' +
    'printf "%s\\n%s\\n" "${d##*/}" "$h"; done';
}
export function parseRemoteDiscovery(raw: string, platform: string): DiscoveredRemoteRuntime | undefined {
  const marker = 'AGENTGO_DISCOVERY_V1\n';
  const offset = raw.lastIndexOf(marker);
  // checked() trims an empty listing's final newline.
  if (offset < 0 && raw.trim().endsWith('AGENTGO_DISCOVERY_V1')) return undefined;
  if (offset < 0) throw new Error(localized($r('app.string.agent_remote_identity_invalid')));
  const lines = raw.slice(offset + marker.length).trim().split('\n');
  if (lines.length > 4096 || lines.length % 2 !== 0) throw new Error(localized($r('app.string.agent_remote_identity_invalid')));
  let best: DiscoveredRemoteRuntime | undefined;
  const pattern = new RegExp('^(\\d+\\.\\d+\\.\\d+)-' + platform + '-([a-f0-9]{12})$');
  for (let i = 0; i < lines.length; i += 2) {
    const match = pattern.exec(lines[i]);
    const sha256 = lines[i + 1];
    if (!match || !runtimeVersionParts(match[1]) || !/^[a-f0-9]{64}$/.test(sha256) || !sha256.startsWith(match[2])) continue;
    if (!best || compareRuntimeVersions(match[1], best.version) > 0) best = { directory: lines[i], version: match[1], sha256 };
  }
  return best;
}

/** Uses only Node built-ins: inspect the shared socket without starting any daemon or loading an old SDK. */
export const EXISTING_REMOTE_BRIDGE: string =
  "const fs=require('node:fs'),net=require('node:net'),os=require('node:os'),path=require('node:path'),crypto=require('node:crypto');" +
  "const missing=()=>{process.stderr.write('AGENTGO_SERVICE_NOT_RUNNING_V1\\n');process.exit(73)};let data;" +
  "try{const s=fs.lstatSync(process.argv[1]);if(!s.isDirectory()||s.isSymbolicLink()||s.uid!==process.getuid())process.exit(74);" +
  "data=fs.realpathSync(process.argv[1])}catch(e){if(e.code==='ENOENT')missing();throw e}" +
  "const root=path.join(os.tmpdir(),'agentgo-'+process.getuid()),key=crypto.createHash('sha256').update(data).digest('hex').slice(0,20);" +
  "try{const s=fs.lstatSync(root);if(!s.isDirectory()||s.isSymbolicLink()||s.uid!==process.getuid())process.exit(74)}" +
  "catch(e){if(e.code==='ENOENT')missing();throw e}" +
  "let connected=false;const socket=net.createConnection(path.join(root,key+'.sock')),timer=setTimeout(()=>process.exit(75),5000);" +
  "socket.on('connect',()=>{connected=true;clearTimeout(timer);process.stdin.pipe(socket);socket.pipe(process.stdout)});" +
  "socket.on('error',e=>{clearTimeout(timer);if(!connected&&['ENOENT','ECONNREFUSED'].includes(e.code))missing();process.exit(76)});" +
  "process.stdin.on('end',()=>socket.end());socket.on('close',()=>process.stdin.destroy());";
export function remoteExistingBridgeCommand(destination: string, base: string, sha256: string, platform: string = ''): string {
  return remoteExecCommand('if ' + remoteInstallationCheck(destination, sha256, platform) + '; then exec ' +
    runtimeNode(destination, platform) + ' -e ' + remoteShellQuote(EXISTING_REMOTE_BRIDGE) + ' ' +
    remoteShellQuote(base + '/data') + '; else printf "%s\\n" ' + remoteShellQuote(REMOTE_INSTALLATION_MISSING_SENTINEL) +
    ' >&2; exit ' + REMOTE_INSTALLATION_MISSING_EXIT_CODE + '; fi');
}
export function remoteInstallScript(destination: string, archive: string, stage: string, sha256: string, version: string,
  platform: string = ''): string {
  const qArchive = remoteShellQuote(archive);
  const qStage = remoteShellQuote(stage);
  const qDest = remoteShellQuote(destination);
  const qLock = remoteShellQuote(destination + '.install-lock');
  const qPrevious = remoteShellQuote(stage + '.previous');
  const cleanup = 'rm -rf ' + qStage + '; rmdir ' + qLock + ' 2>/dev/null || true';
  return 'set -eu; umask 077; ' + (platform === OPENHARMONY_TARGET ? OPENHARMONY_PATH + '; export PATH; ' : '') +
    'if ! mkdir ' + qLock + " 2>/dev/null; then echo \"Another client is installing this component. Try again later.\" >&2; exit 75; fi; " +
    'trap ' + remoteShellQuote(cleanup) + ' EXIT; trap "exit 129" HUP; trap "exit 130" INT; trap "exit 143" TERM; ' +
    'if ' + remoteInstallationCheck(destination, sha256, platform) + '; then rm -f ' + qArchive + '; exit 0; fi; ' +
    'if command -v sha256sum >/dev/null 2>&1; then actual=$(sha256sum < ' + qArchive + '); ' +
    'elif command -v shasum >/dev/null 2>&1; then actual=$(shasum -a 256 < ' + qArchive + '); ' +
    "else echo \"No SHA256 verification tool found\" >&2; exit 1; fi; " +
    'set -- $actual; if test "$1" != ' + remoteShellQuote(sha256) + '; then rm -f ' + qArchive + "; echo \"Component verification failed. Reconnect to transfer it again.\" >&2; exit 74; fi; " +
    'mkdir ' + qStage + '; tar -xJf ' + qArchive + ' -C ' + qStage + '; ' +
    runtimeFiles(stage, platform) + '; ' +
    'actualVersion=$(' + runtimeNode(stage, platform) + ' ' + remoteShellQuote(stage + '/packages/remote/src/cli.mjs') + ' --version); ' +
    'test "$actualVersion" = ' + remoteShellQuote(version) + '; ' +
    'printf %s ' + remoteShellQuote(sha256) + ' > ' + remoteShellQuote(stage + '/.ready') + '; ' +
    // Keep an incomplete old tree: existing processes may still hold files from it.
    // The per-content lock covers quarantine and publication; shared data is outside these paths.
    'if ' + remoteInstallationCheck(destination, sha256, platform) + '; then :; else ' +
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

interface BundledRuntime { descriptor: resourceManager.RawFileDescriptor; users: number; }
/** Concurrent uploads share one descriptor: closing a raw file is keyed by its path, not by the descriptor. */
const bundledRuntimes: Map<string, BundledRuntime> = new Map<string, BundledRuntime>();

/** The signed HAP carries the runtime archives; the phone uploads the matching one over SSH. */
export class RemoteBootstrap {
  private context: common.UIAbilityContext;
  private factory: RemoteChannelFactory;
  private progress: (message: string) => void;
  private cache?: RemoteInstallationCache;
  private timing?: (stage: string, elapsedMs: number) => void;
  private manifestPromise?: Promise<RemoteManifest>;
  private probeOutput?: string;
  private uploads: RemoteUploadStore;
  private cancelled: () => boolean;
  private resumeScope: string;
  constructor(context: common.UIAbilityContext, factory: RemoteChannelFactory, progress: (message: string) => void,
    cache?: RemoteInstallationCache, timing?: (stage: string, elapsedMs: number) => void,
    cancelled: () => boolean = (): boolean => false, resumeScope: string = '') {
    this.context = context; this.factory = factory; this.progress = progress; this.cache = cache; this.timing = timing;
    this.uploads = new RemoteUploadStore(context); this.cancelled = cancelled; this.resumeScope = resumeScope;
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
  private async probe(host: HostProfile, forInstallation: boolean = true): Promise<RemoteProbe> {
    if (!this.probeOutput) {
      this.progress(localized($r('app.string.agent_checking_remote_environment_316')));
      this.probeOutput = await this.timed('probe', (): Promise<string> => this.checked(host, REMOTE_PROBE_SCRIPT));
    }
    return parseRemoteProbe(this.probeOutput, forInstallation);
  }
  /** Use an installed Node as a read-only socket transport before deciding whether any upload is needed. */
  async discover(host: HostProfile): Promise<RemoteInstallation | undefined> {
    this.assertActive();
    const manifest = await this.manifest();
    const probe = await this.probe(host, false);
    const target = selectRemoteTarget(manifest, probe.platform);
    const base = remoteRuntimeBase(probe);
    const raw = await this.checked(host, remoteDiscoveryScript(base, probe.platform));
    const candidate = parseRemoteDiscovery(raw, probe.platform);
    if (!candidate) return undefined;
    const destination = base + '/versions/' + candidate.directory;
    const order = compareRuntimeVersions(candidate.version, manifest.version);
    const startCommand = order > 0 || (order === 0 && candidate.sha256 === target.sha256) ?
      remoteBridgeCommand(destination, base, candidate.sha256, probe.platform) : undefined;
    return { version: manifest.version, sha256: target.sha256, probeOnly: true, startCommand,
      conflictingBuild: order === 0 && candidate.sha256 !== target.sha256,
      command: remoteExistingBridgeCommand(destination, base, candidate.sha256, probe.platform) };
  }
  private installation(host: HostProfile, probe: RemoteProbe, manifest: RemoteManifest, target: RemoteTarget): RemoteInstallation {
    const base = remoteRuntimeBase(probe);
    const command = remoteBridgeCommand(remoteVersionDirectory(base, manifest.version, target), base, target.sha256, probe.platform);
    // Recheck the installed native Node on the next connection; the OS package manager owns it.
    if (probe.platform === OPENHARMONY_TARGET) return { version: manifest.version, sha256: target.sha256, command };
    const record: CachedRemoteInstallation = { key: remoteInstallationKey(host), home: probe.home, platform: probe.platform,
      version: manifest.version, sha256: target.sha256, verifiedAt: Date.now() };
    return { version: manifest.version, sha256: target.sha256, command, cacheRecord: record };
  }
  async cached(host: HostProfile): Promise<RemoteInstallation | undefined> {
    const manifest = await this.manifest();
    let record: CachedRemoteInstallation | undefined;
    try { record = this.cache?.get(host); } catch (_) { return undefined; }
    if (!record || record.platform === OPENHARMONY_TARGET || record.key !== remoteInstallationKey(host) || record.version !== manifest.version ||
      typeof record.home !== 'string' || record.home[0] !== '/' || /[\u0000-\u001f\u007f-\u009f]/.test(record.home)) return undefined;
    const target = manifest.targets.find((item: RemoteTarget) => item.platform === record?.platform);
    if (!target || record.sha256 !== target.sha256) return undefined;
    return this.installation(host, { home: record.home, platform: record.platform }, manifest, target);
  }
  /** Cache the verified bridge installation only after a compatible authenticated daemon handshake. */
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
  private async install(host: HostProfile, script: string): Promise<void> {
    for (let attempt = 0; attempt < 30; attempt++) {
      const result = await this.exec(host, script);
      if (result.exitCode === 0) return;
      if (result.exitCode !== 75 || attempt === 29)
        throw new Error(localized($r('app.string.agent_setup_failed_detail'),
          (result.stderr.trim() || localized($r('app.string.agent_exit_code'), result.exitCode)).slice(0, 600)));
      await new Promise<void>((resolve) => setTimeout(resolve, 1000)); this.assertActive();
    }
  }
  private openBundled(target: RemoteTarget): resourceManager.RawFileDescriptor {
    const shared = bundledRuntimes.get(target.asset);
    if (shared) { shared.users++; return shared.descriptor; }
    let descriptor: resourceManager.RawFileDescriptor;
    try { descriptor = this.context.resourceManager.getRawFdSync(target.asset); }
    catch (_) { throw new Error(localized($r('app.string.agent_missing_platform_runtime'), target.platform)); }
    if (descriptor.length !== target.size) {
      this.context.resourceManager.closeRawFdSync(target.asset);
      throw new Error(localized($r('app.string.agent_missing_platform_runtime'), target.platform));
    }
    bundledRuntimes.set(target.asset, { descriptor, users: 1 });
    return descriptor;
  }
  private closeBundled(target: RemoteTarget): void {
    const shared = bundledRuntimes.get(target.asset);
    if (!shared || --shared.users > 0) return;
    bundledRuntimes.delete(target.asset);
    try { this.context.resourceManager.closeRawFdSync(target.asset); } catch (_) { /* The HAP stays mapped for the process lifetime. */ }
  }
  private async transfer(channel: SshExecChannel, asset: resourceManager.RawFileDescriptor, target: RemoteTarget, offset: number): Promise<SshExecResult> {
    const total = target.size;
    const buffer = new ArrayBuffer(64 * 1024);
    let position = offset;
    while (position < total) {
      this.assertActive();
      const length = fs.readSync(asset.fd, buffer, { offset: asset.offset + position, length: Math.min(buffer.byteLength, total - position) });
      if (length <= 0) throw new Error(localized($r('app.string.agent_missing_platform_runtime'), target.platform));
      await channel.sendBytes(new Uint8Array(buffer, 0, length)); position += length;
    }
    this.assertActive(); await channel.finishInput(); return await channel.done;
  }
  private async upload(host: HostProfile, base: string, archive: string, target: RemoteTarget): Promise<void> {
    const offsetRaw = await this.timed('directories', (): Promise<string> => this.checked(host, remoteUploadProbe(base, archive)));
    const offset = parseRemoteUploadOffset(offsetRaw, target.size);
    if (offset === target.size) return;
    const asset = this.openBundled(target);
    const upload = this.factory((): void => {});
    let progressTimer: number = -1;
    try {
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
        return await this.transfer(upload, asset, target, offset);
      }, 600000, upload));
      if (result.exitCode !== 0) throw new Error(localized($r('app.string.agent_component_upload_failed_it_will_resume_after_reconnecting_315')));
    } finally {
      if (progressTimer !== -1) clearInterval(progressTimer);
      // Preserve the acknowledged partial archive for the next attempt.
      upload.close(); this.closeBundled(target);
    }
  }
  async prepare(host: HostProfile): Promise<RemoteInstallation> {
    this.assertActive();
    const manifest = await this.manifest(); this.assertActive();
    const probe = await this.probe(host); const target = selectRemoteTarget(manifest, probe.platform);
    const base = remoteRuntimeBase(probe);
    const destination = remoteVersionDirectory(base, manifest.version, target);
    const transferKey = JSON.stringify([REMOTE_ENVIRONMENT, remoteInstallationKey(host), target.sha256, this.resumeScope]);
    const installed = await this.timed('marker', (): Promise<string> => this.checked(host,
      'if ' + remoteInstallationCheck(destination, target.sha256, probe.platform) + '; then printf %s ' + remoteShellQuote(target.sha256) + '; fi'));
    if (installed !== target.sha256) {
      const archive = base + '/incoming/' + this.uploads.token(transferKey) + '.tar.xz';
      const stage = destination + '.staging-' + util.generateRandomUUID(true);
      await this.upload(host, base, archive, target);
      this.assertActive();
      this.progress(localized($r('app.string.agent_verifying_and_installing_components_319')));
      await this.timed('install', (): Promise<void> => this.install(host,
        remoteInstallScript(destination, archive, stage, target.sha256, manifest.version, probe.platform)));
    }
    this.assertActive(); this.uploads.forget(transferKey);
    this.progress(localized($r('app.string.agent_starting_agent_320')));
    return this.installation(host, probe, manifest, target);
  }
}
