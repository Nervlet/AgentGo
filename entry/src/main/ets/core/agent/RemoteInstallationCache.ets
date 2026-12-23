import { localized } from '../../shared/i18n/Localization';
import { common } from '@kit.AbilityKit';
import { fileIo } from '@kit.CoreFileKit';
import { util } from '@kit.ArkTS';
import { HostProfile } from '../ssh/HostProfile';

export interface CachedRemoteInstallation {
  key: string;
  home: string;
  platform: string;
  version: string;
  sha256: string;
  verifiedAt: number;
}

const MAX_RECORDS: number = 256;
const MAX_BYTES: number = 256 * 1024;

/** All device-local HiShell connections share one runtime. Its native Node must be probed on every connect. */
export function remoteInstallationKey(host: HostProfile): string {
  if (host.localEnvironment === 'hishell') return 'hishell';
  return JSON.stringify([host.hostname.trim().toLowerCase(), host.port, host.username,
    host.authentication, host.credentialId ?? '']);
}

/** Optional acceleration metadata only. Host trust, authentication and hello remain mandatory. */
export class RemoteInstallationCache {
  private path: string;
  private records: CachedRemoteInstallation[] = [];
  private loaded: boolean = false;

  constructor(context: common.UIAbilityContext) { this.path = context.filesDir + '/agent-installations-v1.json'; }

  private validKey(key: string): boolean {
    if (typeof key !== 'string' || !key || key.length > 1024) return false;
    try {
      const fields = JSON.parse(key) as (string | number)[];
      if (!Array.isArray(fields) || fields.length !== 5) return false;
      const hostname = fields[0]; const port = fields[1]; const username = fields[2];
      const authentication = fields[3]; const credentialId = fields[4];
      return typeof hostname === 'string' && hostname.length > 0 && hostname.length <= 253 &&
        hostname === hostname.trim().toLowerCase() && !/[\s/\\\u0000-\u001f\u007f-\u009f]/.test(hostname) &&
        typeof port === 'number' && Number.isInteger(port) && port > 0 && port <= 65535 &&
        typeof username === 'string' && username.length > 0 && username.length <= 128 &&
        !/[\s\u0000-\u001f\u007f-\u009f]/.test(username) &&
        (authentication === 'privateKey' || authentication === 'password') &&
        typeof credentialId === 'string' && credentialId.length <= 256 &&
        !/[\s\u0000-\u001f\u007f-\u009f]/.test(credentialId) && JSON.stringify(fields) === key;
    } catch (_) { return false; }
  }

  private valid(record: CachedRemoteInstallation): boolean {
    return !!record && this.validKey(record.key) && typeof record.home === 'string' &&
      record.home.startsWith('/') && record.home.length <= 4096 && !/[\u0000-\u001f\u007f-\u009f]/.test(record.home) &&
      (record.platform === 'darwin-arm64' || record.platform === 'linux-x64' || record.platform === 'linux-arm64') &&
      typeof record.version === 'string' && /^[a-zA-Z0-9][a-zA-Z0-9._-]{0,79}$/.test(record.version) &&
      typeof record.sha256 === 'string' && /^[a-f0-9]{64}$/.test(record.sha256) &&
      Number.isSafeInteger(record.verifiedAt) && record.verifiedAt >= 0;
  }

  private copy(record: CachedRemoteInstallation): CachedRemoteInstallation {
    return { key: record.key, home: record.home, platform: record.platform, version: record.version,
      sha256: record.sha256, verifiedAt: record.verifiedAt };
  }

  private load(): void {
    if (this.loaded) return;
    this.loaded = true;
    try {
      if (!fileIo.accessSync(this.path) || fileIo.statSync(this.path).size > MAX_BYTES) return;
      const text = fileIo.readTextSync(this.path);
      if (text.length > MAX_BYTES || new util.TextEncoder().encodeInto(text).length > MAX_BYTES) return;
      const records = JSON.parse(text) as CachedRemoteInstallation[];
      if (!Array.isArray(records) || records.length > MAX_RECORDS) return;
      const keys: Set<string> = new Set<string>();
      for (const record of records) {
        if (!this.valid(record) || keys.has(record.key)) return;
        keys.add(record.key);
      }
      this.records = records.map((record: CachedRemoteInstallation) => this.copy(record));
    } catch (_) { /* A damaged or unavailable cache only causes the normal connection path. */ }
  }

  get(host: HostProfile): CachedRemoteInstallation | undefined {
    this.load();
    try {
      const key = remoteInstallationKey(host);
      if (!this.validKey(key) || host.removed) return undefined;
      const record = this.records.find((item: CachedRemoteInstallation) => item.key === key);
      return record ? this.copy(record) : undefined;
    } catch (_) { return undefined; }
  }

  put(host: HostProfile, record: CachedRemoteInstallation): void {
    this.load();
    try {
      const key = remoteInstallationKey(host);
      if (host.removed || !this.valid(record) || record.key !== key) return;
      const next = this.records.filter((item: CachedRemoteInstallation) => item.key !== key)
        .concat([this.copy(record)]).sort((left: CachedRemoteInstallation, right: CachedRemoteInstallation) =>
          left.verifiedAt - right.verifiedAt);
      if (next.length > MAX_RECORDS) next.splice(0, next.length - MAX_RECORDS);
      let bytes = new util.TextEncoder().encodeInto(JSON.stringify(next));
      while (bytes.length > MAX_BYTES && next.length > 0) {
        next.shift(); bytes = new util.TextEncoder().encodeInto(JSON.stringify(next));
      }
      this.records = next;
      this.write(bytes);
    } catch (_) { /* Cache writes must never prevent a usable SSH connection. */ }
  }

  remove(host: HostProfile): void {
    this.load();
    try {
      const key = remoteInstallationKey(host);
      if (!this.validKey(key)) return;
      const next = this.records.filter((item: CachedRemoteInstallation) => item.key !== key);
      if (next.length === this.records.length) return;
      // Invalidate this process even when storage is full or temporarily unavailable.
      this.records = next;
      this.write(new util.TextEncoder().encodeInto(JSON.stringify(next)));
    } catch (_) { /* A failed removal cannot block the fallback installation path. */ }
  }

  private write(bytes: Uint8Array): void {
    const temporary = this.path + '.tmp-' + Date.now() + '-' + Math.floor(Math.random() * 1000000000);
    let fd: number = -1;
    try {
      fd = fileIo.openSync(temporary, fileIo.OpenMode.CREATE | fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.TRUNC).fd;
      let offset = 0;
      while (offset < bytes.length) {
        const count = fileIo.writeSync(fd, bytes.slice(offset).buffer as ArrayBuffer);
        if (!Number.isInteger(count) || count <= 0 || count > bytes.length - offset) throw new Error(localized($r('app.string.agent_cache_write_incomplete_321')));
        offset += count;
      }
      fileIo.fsyncSync(fd);
      fileIo.closeSync(fd); fd = -1;
      fileIo.renameSync(temporary, this.path);
    } catch (_) { /* Retain the previous complete file if any atomic-write step fails. */ }
    finally {
      if (fd !== -1) { try { fileIo.closeSync(fd); } catch (_) {} }
      try { if (fileIo.accessSync(temporary)) fileIo.unlinkSync(temporary); } catch (_) {}
    }
  }
}
