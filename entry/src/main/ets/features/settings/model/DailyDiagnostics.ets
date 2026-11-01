import { localized } from '../../../shared/i18n/Localization';
export const DIAGNOSTIC_DAY_MS: number = 24 * 60 * 60 * 1000;
export const DIAGNOSTIC_CODES: string[] = ['APP_UNHANDLED_REJECTION', 'APP_CRASH', 'APP_FREEZE',
  'APP_WINDOW_FAILED', 'APP_PAGE_LOAD_FAILED', 'PLUGIN_NETWORK_FAILED', 'PLUGIN_DOWNLOAD_FAILED', 'PLUGIN_INTEGRITY_FAILED',
  'PLUGIN_COMMAND_MISSING', 'PLUGIN_RESOURCE_MISSING', 'PLUGIN_STORAGE_FULL', 'PLUGIN_PERMISSION_FAILED', 'DEPENDENCY_INSTALL_FAILED',
  'PLUGIN_PLATFORM_UNSUPPORTED', 'PLUGIN_OPERATION_FAILED'];
export const DIAGNOSTIC_MODULES: string[] = ['app', 'browser-use', 'web-access'];
export const DIAGNOSTIC_STAGES: string[] = ['runtime', 'window', 'page', 'prepare', 'files', 'download-tools', 'extract-tools',
  'dependencies', 'download-browser', 'extract-browser', 'verify', 'activate'];
const PLATFORMS: string[] = ['phone', 'tablet', '2in1', 'unknown', 'linux-x64', 'linux-arm64', 'darwin-arm64'];

/** Closed, technical fields only. Never accept error text, stacks, paths, hosts or session IDs. */
export interface DiagnosticFault { module: string; stage: string; code: string; platform: string; build: string; }
export interface DiagnosticGroup extends DiagnosticFault { count: number; firstSeen: number; lastSeen: number; }
export interface DiagnosticBucket { day: string; groups: DiagnosticGroup[]; omitted: number; }
export interface DiagnosticEnvironment { version: string; buildNumber: string; sourceBuild: string; product: string; sdkApi: number; }
export interface DiagnosticReport { id: string; createdAt: number; bucket: DiagnosticBucket; environment: DiagnosticEnvironment; }
export interface DiagnosticDelivery { report: DiagnosticReport; slotDay: string; attempts: number; nextAttemptAt: number; }
export interface DiagnosticSeen { id: string; at: number; }
export interface DailyDiagnosticState {
  enabled: boolean; consentAt: number; buckets: DiagnosticBucket[]; seen: DiagnosticSeen[];
  lastSlotDay: string; lastSlotAt: number; lastSuccessAt: number; sealedDay: string;
  pending?: DiagnosticDelivery; outcome: string;
}
const OUTCOMES: string[] = ['', 'pending', 'sent', 'failed', 'expired'];
export function diagnosticDay(time: number): string { return new Date(time).toISOString().slice(0, 10); }
export function emptyDailyDiagnostics(): DailyDiagnosticState {
  return { enabled: false, consentAt: 0, buckets: [], seen: [], lastSlotDay: '', lastSlotAt: 0,
    lastSuccessAt: 0, sealedDay: '', outcome: '' };
}
function timestamp(value: number): boolean { return Number.isSafeInteger(value) && value >= 0 && value <= 8640000000000000; }
function day(value: string): boolean {
  if (value === '') return true;
  const parsed = Date.parse(value);
  return /^\d{4}-\d{2}-\d{2}$/.test(value) && Number.isFinite(parsed) && diagnosticDay(parsed) === value;
}
export function diagnosticId(value: string): boolean { return typeof value === 'string' && /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(value); }
export function validDiagnosticFault(fault: DiagnosticFault): boolean {
  return !!fault && DIAGNOSTIC_MODULES.includes(fault.module) && DIAGNOSTIC_STAGES.includes(fault.stage) &&
    DIAGNOSTIC_CODES.includes(fault.code) && PLATFORMS.includes(fault.platform) &&
    (fault.build === 'unknown' || /^[0-9a-f]{64}$/.test(fault.build)) &&
    (fault.module === 'app' ? fault.code.startsWith('APP_') : !fault.code.startsWith('APP_'));
}
function validBucket(bucket: DiagnosticBucket): boolean {
  return !!bucket && typeof bucket.day === 'string' && bucket.day !== '' && day(bucket.day) &&
    Number.isInteger(bucket.omitted) && bucket.omitted >= 0 && bucket.omitted <= 999999 &&
    Array.isArray(bucket.groups) && bucket.groups.length > 0 && bucket.groups.length <= 20 &&
    bucket.groups.every((group: DiagnosticGroup): boolean => validDiagnosticFault(group) && Number.isInteger(group.count) &&
      group.count > 0 && group.count <= 999999 && timestamp(group.firstSeen) && timestamp(group.lastSeen) && group.firstSeen <= group.lastSeen);
}
export function validDiagnosticEnvironment(value: DiagnosticEnvironment): boolean {
  return !!value && typeof value.version === 'string' && /^[0-9A-Za-z.+-]{1,64}$/.test(value.version) && /^\d{1,12}$/.test(value.buildNumber) &&
    /^[0-9a-f]{64}$/.test(value.sourceBuild) && ['dev', 'stable'].includes(value.product) &&
    Number.isInteger(value.sdkApi) && value.sdkApi >= 12 && value.sdkApi <= 1000;
}
export function validDiagnosticReport(value: DiagnosticReport): boolean {
  return !!value && diagnosticId(value.id) && timestamp(value.createdAt) && validBucket(value.bucket) && validDiagnosticEnvironment(value.environment);
}
export function validDailyDiagnostics(value: DailyDiagnosticState): boolean {
  return !!value && typeof value.enabled === 'boolean' && timestamp(value.consentAt) && (!value.enabled || value.consentAt > 0) &&
    Array.isArray(value.buckets) && value.buckets.length <= 8 && value.buckets.every(validBucket) &&
    new Set<string>(value.buckets.map((bucket: DiagnosticBucket): string => bucket.day)).size === value.buckets.length &&
    Array.isArray(value.seen) && value.seen.length <= 512 && value.seen.every((seen: DiagnosticSeen): boolean => diagnosticId(seen.id) && timestamp(seen.at)) &&
    day(value.lastSlotDay) && day(value.sealedDay) && timestamp(value.lastSlotAt) && timestamp(value.lastSuccessAt) && OUTCOMES.includes(value.outcome) &&
    (!value.pending || validDiagnosticReport(value.pending.report) && value.pending.slotDay !== '' && day(value.pending.slotDay) &&
      Number.isInteger(value.pending.attempts) && value.pending.attempts >= 0 && value.pending.attempts <= 3 && timestamp(value.pending.nextAttemptAt));
}
function groupKey(fault: DiagnosticFault): string { return [fault.module, fault.stage, fault.code, fault.platform, fault.build].join(':'); }

/** UTC-day logical-report budget, with a rolling 24-hour guard; retries keep the original UUID and body. */
export class DailyDiagnostics {
  state: DailyDiagnosticState;
  constructor(saved?: DailyDiagnosticState) {
    if (saved !== undefined && !validDailyDiagnostics(saved)) throw new Error(localized($r('app.string.settings_cannot_read_automatic_diagnostics_the_original_file_has_been_pres_8')));
    this.state = saved ? JSON.parse(JSON.stringify(saved)) as DailyDiagnosticState : emptyDailyDiagnostics();
  }
  setEnabled(enabled: boolean, now: number): void {
    if (this.state.enabled === enabled) return;
    this.state.enabled = enabled; this.state.consentAt = enabled ? now : 0;
    this.state.buckets = []; this.state.seen = []; this.state.pending = undefined; this.state.outcome = '';
    // Toggling consent must not reset an already claimed daily budget.
  }
  prune(now: number): void {
    const cutoff = diagnosticDay(now - 7 * DIAGNOSTIC_DAY_MS);
    this.state.buckets = this.state.buckets.filter((bucket: DiagnosticBucket): boolean => bucket.day >= cutoff);
    this.state.seen = this.state.seen.filter((seen: DiagnosticSeen): boolean => seen.at >= now - 7 * DIAGNOSTIC_DAY_MS);
    if (this.state.pending && this.state.pending.report.bucket.day < cutoff) {
      this.state.pending = undefined; this.state.outcome = 'expired';
    }
  }
  capture(fault: DiagnosticFault, occurredAt: number, now: number, once: string = ''): boolean {
    if (!this.state.enabled || !validDiagnosticFault(fault) || !timestamp(occurredAt) || occurredAt < this.state.consentAt ||
      occurredAt > now + 60000 || occurredAt < now - 7 * DIAGNOSTIC_DAY_MS || once && !diagnosticId(once)) return false;
    this.prune(now);
    if (once && this.state.seen.some((seen: DiagnosticSeen): boolean => seen.id === once)) return false;
    if (once) { this.state.seen.push({ id: once, at: now }); this.state.seen = this.state.seen.slice(-512); }
    let date = diagnosticDay(occurredAt);
    if (date <= this.state.sealedDay) date = diagnosticDay(now); // Late system events never modify an in-flight report.
    let bucket = this.state.buckets.find((value: DiagnosticBucket): boolean => value.day === date);
    if (!bucket) {
      bucket = { day: date, groups: [], omitted: 0 }; this.state.buckets.push(bucket);
      this.state.buckets = this.state.buckets.sort((a: DiagnosticBucket, b: DiagnosticBucket): number => a.day.localeCompare(b.day)).slice(-8);
    }
    const found = bucket.groups.find((group: DiagnosticGroup): boolean => groupKey(group) === groupKey(fault));
    if (found) { found.count = Math.min(999999, found.count + 1); found.firstSeen = Math.min(found.firstSeen, occurredAt); found.lastSeen = Math.max(found.lastSeen, occurredAt); }
    else if (bucket.groups.length < 20) bucket.groups.push({ module: fault.module, stage: fault.stage, code: fault.code,
      platform: fault.platform, build: fault.build, count: 1, firstSeen: occurredAt, lastSeen: occurredAt });
    else bucket.omitted = Math.min(999999, bucket.omitted + 1);
    return true;
  }
  beginAttempt(now: number, id: string, environment: DiagnosticEnvironment): DiagnosticReport | undefined {
    if (!this.state.enabled || now < this.state.lastSlotAt || now < this.state.lastSuccessAt) return undefined;
    this.prune(now);
    const today = diagnosticDay(now);
    if (this.state.pending && this.state.pending.attempts >= 3 && now >= this.state.pending.nextAttemptAt) {
      this.state.pending = undefined; this.state.outcome = 'failed'; // A restart after the final reservation cannot retry a fourth time.
    }
    if (!this.state.pending) {
      if (!diagnosticId(id) || !validDiagnosticEnvironment(environment) || this.state.lastSlotDay >= today || this.state.lastSlotAt && now - this.state.lastSlotAt < DIAGNOSTIC_DAY_MS) return undefined;
      const bucket = this.state.buckets.filter((value: DiagnosticBucket): boolean => value.day < today).sort((a: DiagnosticBucket, b: DiagnosticBucket): number => a.day.localeCompare(b.day))[0];
      if (!bucket) return undefined;
      this.state.buckets = this.state.buckets.filter((value: DiagnosticBucket): boolean => value !== bucket);
      this.state.sealedDay = bucket.day;
      this.state.pending = { report: { id, createdAt: now, bucket, environment: { version: environment.version, buildNumber: environment.buildNumber,
        sourceBuild: environment.sourceBuild, product: environment.product, sdkApi: environment.sdkApi } }, slotDay: today, attempts: 0, nextAttemptAt: 0 };
      this.state.lastSlotDay = today; this.state.lastSlotAt = now;
    }
    const pending = this.state.pending;
    if (pending.attempts >= 3 || now < pending.nextAttemptAt) return undefined;
    if (pending.slotDay !== today) {
      if (this.state.lastSlotDay >= today || now - this.state.lastSlotAt < DIAGNOSTIC_DAY_MS) return undefined;
      pending.slotDay = today; this.state.lastSlotDay = today; this.state.lastSlotAt = now;
    }
    pending.attempts++; pending.nextAttemptAt = now + (pending.attempts === 1 ? 5 : 30) * 60 * 1000;
    this.state.outcome = 'pending';
    return JSON.parse(JSON.stringify(pending.report)) as DiagnosticReport;
  }
  complete(id: string, accepted: boolean, now: number): void {
    const pending = this.state.pending;
    if (!pending || pending.report.id !== id) return;
    if (accepted) {
      this.state.pending = undefined; this.state.lastSuccessAt = now; this.state.outcome = 'sent';
      const today = diagnosticDay(now);
      if (this.state.lastSlotDay < today) { this.state.lastSlotDay = today; this.state.lastSlotAt = now; }
    }
    else if (pending.attempts >= 3) { this.state.pending = undefined; this.state.outcome = 'failed'; }
    else this.state.outcome = 'failed';
  }
}
