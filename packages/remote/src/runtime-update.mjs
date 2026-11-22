import { fail } from './errors.mjs';
import { compareRuntimeVersions, parseRuntimeVersion } from './runtime-version.mjs';

/** A short, connection-owned admission lease. Reads, accepted work and cancellation remain available. */
export class RuntimeUpdateGate {
  constructor(version, { pid = process.pid, now = () => performance.now(), leaseMs = 15000 } = {}) {
    this.version = version; this.pid = pid; this.now = now; this.leaseMs = leaseMs; this.leases = new Map();
  }
  validate(params) {
    if (params.maintenance !== true || params.expectedPid !== this.pid)
      fail('MAINTENANCE_REQUIRED', 'Runtime maintenance requires intent and the current process identity.');
    if (!parseRuntimeVersion(params.targetVersion)) fail('INVALID_ARGUMENT', 'Invalid target runtime version.');
    if (compareRuntimeVersions(params.targetVersion, this.version) <= 0)
      fail('UPGRADE_NOT_NEWER', 'The remote runtime is already current or newer. Reconnect without downgrading.');
  }
  target() {
    let target;
    for (const [owner, lease] of this.leases) {
      if (lease.until <= this.now()) { this.leases.delete(owner); continue; }
      if (!target || compareRuntimeVersions(lease.version, target) > 0) target = lease.version;
    }
    return target;
  }
  begin(owner, params) {
    this.validate(params); this.target();
    if (!this.leases.has(owner) && this.leases.size >= 64) fail('CAPACITY_EXCEEDED', 'Too many runtime maintenance connections.');
    this.leases.set(owner, { version: params.targetVersion, until: this.now() + this.leaseMs });
  }
  release(owner) { this.leases.delete(owner); }
  admit() {
    if (this.target()) fail('SERVER_UPDATING', 'A runtime update is waiting for existing work. New tasks will be available after reconnection.');
  }
  checkHandover(target) {
    const selected = this.target();
    if (target && selected && compareRuntimeVersions(target, selected) < 0)
      fail('UPGRADE_NOT_NEWER', 'Another client has prepared a newer runtime. Wait for its handover and reconnect.');
  }
}
