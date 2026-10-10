import { rcp } from '@kit.RemoteCommunicationKit';
import { util } from '@kit.ArkTS';
import { deviceInfo } from '@kit.BasicServicesKit';
import { BuildVersions } from '../model/BuildVersions';
import { FeedbackConfig } from '../model/FeedbackConfig';
import { FeedbackIncident } from '../model/FeedbackDiagnostics';
import { DiagnosticReport, DiagnosticGroup, validDiagnosticReport } from '../model/DailyDiagnostics';

interface FeedbackExceptionMechanism { type: string; handled: boolean; synthetic: boolean; }
interface FeedbackException { type: string; value: string; mechanism: FeedbackExceptionMechanism; }
interface FeedbackEventProperties {
  $exception_list: FeedbackException[];
  $exception_level: string;
  $exception_fingerprint: string;
  $process_person_profile: boolean;
  $geoip_disable: boolean;
  $ip: string;
  source: string;
  category: string;
  error_code: string;
  model: string;
  connected: boolean;
  app_version: string;
  app_build: string;
  mobile_pi: string;
  remote_runtime: string;
  os_version: string;
  sdk_api: number;
  device_type: string;
  diagnostics: string;
}
interface FeedbackEvent {
  api_key: string;
  uuid: string;
  distinct_id: string;
  event: string;
  timestamp: string;
  properties: FeedbackEventProperties;
}
interface DailyErrorProperties { module: string; stage: string; code: string; platform: string; source_build: string; count: number; first_seen: number; last_seen: number; }
interface DailyEventProperties {
  $process_person_profile: boolean; $geoip_disable: boolean; $ip: string; report_day: string;
  app_version: string; app_build: string; source_build: string; app_product: string; sdk_api: number;
  omitted_occurrences: number; error_groups: DailyErrorProperties[];
}
interface DailyEvent { api_key: string; uuid: string; distinct_id: string; event: string; timestamp: string; properties: DailyEventProperties; }
interface FeedbackResponse { status?: number | string; quota_limited?: string[]; error?: string; }
interface FeedbackDelivery { identity: string; createdAt: number; body: string; sent: boolean; }

/** Explicit feedback and opt-in daily diagnostics. No SDK, user profile or persistent device ID. */
export class FeedbackReporter {
  private deliveries: FeedbackDelivery[] = [];
  private pending?: Promise<string>;
  private pendingIdentity: string = '';
  private session?: rcp.Session;
  private disposed: boolean = false;

  submit(identity: string, incident: FeedbackIncident, diagnostics: string): Promise<string> {
    if (this.disposed) return Promise.reject(new Error('反馈服务尚未就绪'));
    if (this.pending) return identity === this.pendingIdentity ? this.pending : Promise.reject(new Error('正在反馈，请稍候'));
    if (!/^phc_[A-Za-z0-9_-]+$/.test(FeedbackConfig.posthogProjectToken) ||
      FeedbackConfig.posthogHost !== 'https://eu.i.posthog.com') {
      return Promise.reject(new Error('一键反馈暂不可用，请在设置中通过邮件反馈'));
    }
    this.deliveries = this.deliveries.filter((item: FeedbackDelivery): boolean => Date.now() - item.createdAt < 10 * 60 * 1000);
    let delivery = this.deliveries.find((item: FeedbackDelivery): boolean => item.identity === identity);
    if (delivery?.sent) return Promise.resolve('这条问题已反馈');
    if (!delivery) {
      const id = util.generateRandomUUID();
      const event: FeedbackEvent = {
        api_key: FeedbackConfig.posthogProjectToken, uuid: id, distinct_id: id, event: '$exception',
        timestamp: new Date(incident.occurredAt).toISOString(),
        properties: {
          $exception_list: [{ type: incident.code, value: incident.summary,
            mechanism: { type: 'agentgo.user_feedback', handled: true, synthetic: true } }],
          $exception_level: 'error', $exception_fingerprint: incident.source + ':' + incident.code + ':' + incident.summary,
          $process_person_profile: false, $geoip_disable: true, $ip: '0.0.0.0',
          source: incident.source, category: incident.category, error_code: incident.code, model: incident.modelId,
          connected: incident.connected, app_version: BuildVersions.appVersion, app_build: BuildVersions.appBuild,
          mobile_pi: BuildVersions.mobilePiDurable, remote_runtime: BuildVersions.remoteRuntime,
          os_version: deviceInfo.osFullName, sdk_api: deviceInfo.sdkApiVersion, device_type: deviceInfo.deviceType,
          diagnostics: diagnostics.slice(0, 6000)
        }
      };
      delivery = { identity, createdAt: Date.now(), body: JSON.stringify(event), sent: false };
      this.deliveries.push(delivery);
      if (this.deliveries.length > 20) this.deliveries.shift();
    }
    this.pendingIdentity = identity;
    this.pending = this.send(delivery).finally((): void => { this.pending = undefined; this.pendingIdentity = ''; });
    return this.pending;
  }

  /** One custom analytics event, not a batch of exceptions or a fabricated exception chain. */
  submitDaily(report: DiagnosticReport): Promise<string> {
    if (this.disposed || !validDiagnosticReport(report)) return Promise.reject(new Error('自动诊断记录无效'));
    if (!/^phc_[A-Za-z0-9_-]+$/.test(FeedbackConfig.posthogProjectToken) || FeedbackConfig.posthogHost !== 'https://eu.i.posthog.com')
      return Promise.reject(new Error('自动诊断发送暂不可用'));
    const event: DailyEvent = { api_key: FeedbackConfig.posthogProjectToken, uuid: report.id, distinct_id: report.id,
      event: 'agentgo_daily_diagnostics', timestamp: new Date(report.createdAt).toISOString(), properties: {
        $process_person_profile: false, $geoip_disable: true, $ip: '0.0.0.0',
        report_day: report.bucket.day, app_version: report.environment.version, app_build: report.environment.buildNumber,
        source_build: report.environment.sourceBuild, app_product: report.environment.product, sdk_api: report.environment.sdkApi,
        omitted_occurrences: report.bucket.omitted,
        error_groups: report.bucket.groups.map((group: DiagnosticGroup): DailyErrorProperties => ({ module: group.module, stage: group.stage, code: group.code,
          platform: group.platform, source_build: group.build, count: group.count, first_seen: group.firstSeen, last_seen: group.lastSeen }))
      } };
    const body = JSON.stringify(event);
    if (body.length > 32768) return Promise.reject(new Error('自动诊断记录过大'));
    return this.send({ identity: report.id, createdAt: report.createdAt, body, sent: false });
  }

  private async send(delivery: FeedbackDelivery): Promise<string> {
    const session = rcp.createSession(); this.session = session;
    const bytes = new Uint8Array(8192); let length = 0; let overflow = false;
    try {
      const request = new rcp.Request(FeedbackConfig.posthogHost + '/i/v0/e/', 'POST',
        { 'Content-Type': 'application/json', 'Accept': 'application/json' }, delivery.body, undefined, undefined, {
          proxy: 'system', transfer: { autoRedirect: false, timeout: { connectMs: 8000, transferMs: 15000 } },
          tracing: { verbose: false, httpEventsHandler: { onDataReceive: (data: ArrayBuffer): void => {
            if (overflow) return;
            if (length + data.byteLength > bytes.byteLength) { overflow = true; session.cancel(); return; }
            bytes.set(new Uint8Array(data), length); length += data.byteLength;
          } } }
        });
      const response = await session.fetch(request);
      if (this.disposed || overflow || response.statusCode !== 200) throw new Error('feedback rejected');
      const reply = JSON.parse(new util.TextDecoder('utf-8', { fatal: true }).decodeToString(bytes.subarray(0, length))) as FeedbackResponse;
      if (!reply || (reply.status !== 1 && reply.status !== 'Ok' && reply.status !== 'ok') || reply.error ||
        (reply.quota_limited !== undefined && (!Array.isArray(reply.quota_limited) || reply.quota_limited.length > 0))) {
        throw new Error('feedback not accepted');
      }
      delivery.sent = true;
      return '诊断信息已提交，谢谢反馈';
    } catch (_) {
      throw new Error('反馈未能发送，请重试；也可在设置中通过邮件反馈');
    } finally { bytes.fill(0); session.close(); if (this.session === session) this.session = undefined; }
  }

  dispose(): void {
    this.disposed = true; this.session?.cancel(); this.deliveries = [];
  }
}
