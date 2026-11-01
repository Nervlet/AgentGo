import { localized } from '../../../shared/i18n/Localization';
import { common, errorManager } from '@kit.AbilityKit';
import { hiAppEvent } from '@kit.PerformanceAnalysisKit';
import { deviceInfo } from '@kit.BasicServicesKit';
import { connection } from '@kit.NetworkKit';
import { util } from '@kit.ArkTS';
import BuildProfile from 'BuildProfile';
import { readSettingsFile, writeSettingsFile } from '../../../core/storage/SettingsFile';
import { CuratedPluginState } from '../../../core/plugins/CuratedPluginModels';
import { BuildVersions } from '../model/BuildVersions';
import { DailyDiagnostics, DailyDiagnosticState, DiagnosticEnvironment, diagnosticId, diagnosticDay } from '../model/DailyDiagnostics';
import { FeedbackReporter } from './FeedbackReporter';

/** Opt-in, bounded technical diagnostics. Session errors and user-authored data never enter this collector. */
export class AppDiagnosticsRuntime {
  private static path: string = '';
  private static model: DailyDiagnostics = new DailyDiagnostics();
  private static reporter: FeedbackReporter = new FeedbackReporter();
  private static foregroundActive: boolean = false;
  private static generation: number = 0;
  private static sending: boolean = false;
  private static saveTimer: number = -1;
  private static sendTimer: number = -1;
  private static storageError: boolean = false;
  private static dirty: boolean = false;
  private static readable: boolean = true;
  private static watcher?: hiAppEvent.Watcher;
  private static holder?: hiAppEvent.AppEventPackageHolder;
  private static rejectionObserver = (_reason: Error, _promise: Promise<void>): void => {
    AppDiagnosticsRuntime.record('APP_UNHANDLED_REJECTION', true);
  };
  static configure(context: common.UIAbilityContext): void {
    if (AppDiagnosticsRuntime.path) return;
    AppDiagnosticsRuntime.path = context.filesDir + '/app-daily-diagnostics.json';
    try {
      const text = readSettingsFile(AppDiagnosticsRuntime.path, 131072);
      AppDiagnosticsRuntime.model = new DailyDiagnostics(text !== undefined ? JSON.parse(text) as DailyDiagnosticState : undefined);
      const before = JSON.stringify(AppDiagnosticsRuntime.model.state);
      AppDiagnosticsRuntime.model.prune(Date.now());
      if (before !== JSON.stringify(AppDiagnosticsRuntime.model.state)) AppDiagnosticsRuntime.collected();
    } catch (_) { AppDiagnosticsRuntime.readable = false; AppDiagnosticsRuntime.storageError = true; }
    AppDiagnosticsRuntime.publish(); AppDiagnosticsRuntime.observe();
  }
  static setEnabled(enabled: boolean): void {
    if (!AppDiagnosticsRuntime.path || !AppDiagnosticsRuntime.readable) throw new Error(localized($r('app.string.settings_cannot_read_automatic_diagnostics_the_original_file_is_preserved__67')));
    AppDiagnosticsRuntime.generation++;
    AppDiagnosticsRuntime.reporter.dispose(); AppDiagnosticsRuntime.reporter = new FeedbackReporter();
    AppDiagnosticsRuntime.stopObservers();
    const previous = JSON.stringify(AppDiagnosticsRuntime.model.state);
    AppDiagnosticsRuntime.model.setEnabled(enabled, Date.now()); AppDiagnosticsRuntime.dirty = true;
    try { AppDiagnosticsRuntime.flush(); }
    catch (_) {
      if (enabled) AppDiagnosticsRuntime.model = new DailyDiagnostics(JSON.parse(previous) as DailyDiagnosticState);
      AppDiagnosticsRuntime.publish(); AppDiagnosticsRuntime.observe();
      throw new Error(enabled ? localized($r('app.string.settings_automatic_diagnostics_settings_have_not_been_saved_sending_is_dis_68')) : localized($r('app.string.settings_automatic_diagnostics_stopped_for_this_run_but_the_setting_was_no_69')));
    }
    AppDiagnosticsRuntime.publish(); AppDiagnosticsRuntime.observe(); AppDiagnosticsRuntime.schedule();
  }
  private static publish(): void {
    const state = AppDiagnosticsRuntime.model.state;
    AppStorage.setOrCreate('appDailyDiagnosticsEnabled', state.enabled);
    AppStorage.setOrCreate('appDailyDiagnosticsStatus', AppDiagnosticsRuntime.statusText());
  }
  static statusText(): string {
    const state = AppDiagnosticsRuntime.model.state;
    return AppDiagnosticsRuntime.storageError ? localized($r('app.string.settings_diagnostics_cannot_be_saved_right_now_and_will_not_be_sent_automa_70')) :
      !state.enabled ? localized($r('app.string.settings_off_automatic_diagnostics_are_neither_collected_nor_sent_71')) : state.outcome === 'sent' ? state.lastSlotDay >= diagnosticDay(Date.now()) ? localized($r('app.string.settings_the_previous_daily_report_was_submitted_no_second_report_will_be__72')) : localized($r('app.string.settings_the_previous_daily_report_was_submitted_new_errors_will_be_sent_i_73')) :
      state.outcome === 'failed' ? state.pending ? localized($r('app.string.settings_the_daily_report_has_not_arrived_limited_retries_will_run_without_74')) : localized($r('app.string.settings_the_daily_report_could_not_be_delivered_retries_for_this_report_h_75')) : localized($r('app.string.settings_collected_only_when_errors_occur_sent_when_online_in_the_foregrou_76'));
  }
  private static flush(): void {
    if (AppDiagnosticsRuntime.saveTimer !== -1) clearTimeout(AppDiagnosticsRuntime.saveTimer);
    AppDiagnosticsRuntime.saveTimer = -1;
    if (!AppDiagnosticsRuntime.dirty) return;
    try {
      writeSettingsFile(AppDiagnosticsRuntime.path, JSON.stringify(AppDiagnosticsRuntime.model.state));
      AppDiagnosticsRuntime.storageError = false; AppDiagnosticsRuntime.dirty = false;
    } catch (error) { AppDiagnosticsRuntime.storageError = true; throw error as Error; }
  }
  private static collected(immediate: boolean = false): void {
    AppDiagnosticsRuntime.dirty = true;
    if (immediate) { try { AppDiagnosticsRuntime.flush(); } catch (_) {} }
    else if (AppDiagnosticsRuntime.saveTimer === -1) AppDiagnosticsRuntime.saveTimer = setTimeout((): void => {
      AppDiagnosticsRuntime.saveTimer = -1;
      try { AppDiagnosticsRuntime.flush(); } catch (_) {}
      AppDiagnosticsRuntime.publish();
    }, 500);
    AppDiagnosticsRuntime.publish();
  }
  static record(code: string, immediate: boolean = false, at: number = Date.now(), once: string = '', historical: boolean = false): void {
    const platform = ['phone', 'tablet', '2in1'].includes(deviceInfo.deviceType) ? deviceInfo.deviceType : 'unknown';
    if (AppDiagnosticsRuntime.model.capture({ module: 'app', stage: code === 'APP_WINDOW_FAILED' ? 'window' :
      code === 'APP_PAGE_LOAD_FAILED' ? 'page' : 'runtime', code, platform,
      build: historical ? 'unknown' : BuildVersions.appSourceSha256 }, at, Date.now(), once)) AppDiagnosticsRuntime.collected(immediate);
  }
  static curated(state: CuratedPluginState): void {
    const failure = state.failure;
    if (!failure || !diagnosticId(failure.id)) return;
    const platform = ['linux-x64', 'linux-arm64', 'darwin-arm64'].includes(failure.platform) ? failure.platform : 'unknown';
    if (AppDiagnosticsRuntime.model.capture({ module: state.id, stage: failure.stage, code: failure.code, platform,
      build: BuildVersions.appSourceSha256 }, failure.occurredAt, Date.now(), failure.id)) AppDiagnosticsRuntime.collected();
  }
  private static observe(): void {
    if (!AppDiagnosticsRuntime.model.state.enabled) return;
    // Do not install errorManager.on('error'): it suppresses the platform's normal fatal exit.
    // Uncaught JS/native crashes use system crash events; rejected promises use a non-fatal observer.
    try { errorManager.on('unhandledRejection', AppDiagnosticsRuntime.rejectionObserver); } catch (_) {}
    try {
      const watcher: hiAppEvent.Watcher = { name: 'agentgo_daily_errors',
        appEventFilters: [{ domain: hiAppEvent.domain.OS, names: [hiAppEvent.event.APP_CRASH, hiAppEvent.event.APP_FREEZE] }],
        onReceive: (_domain: string, groups: hiAppEvent.AppEventGroup[]): void => {
          groups.forEach((group: hiAppEvent.AppEventGroup): void => group.appEventInfos.forEach((event: hiAppEvent.AppEventInfo): void => {
            const code = event.name === hiAppEvent.event.APP_CRASH ? 'APP_CRASH' : event.name === hiAppEvent.event.APP_FREEZE ? 'APP_FREEZE' : '';
            const at = event.params['time'] as number;
            // Read only the event name and timestamp, never external_log, reasons, process names or dump files.
            if (code && typeof at === 'number' && Number.isSafeInteger(at)) {
              const once = '00000000-0000-0000-' + (code === 'APP_CRASH' ? '0001' : '0002') + '-' + at.toString(16).padStart(12, '0');
              AppDiagnosticsRuntime.record(code, true, at, once, true);
            }
          }));
        } };
      AppDiagnosticsRuntime.holder = hiAppEvent.addWatcher(watcher); AppDiagnosticsRuntime.watcher = watcher;
    } catch (_) {}
  }
  private static stopObservers(): void {
    try { errorManager.off('unhandledRejection', AppDiagnosticsRuntime.rejectionObserver); } catch (_) {}
    if (AppDiagnosticsRuntime.watcher) { try { hiAppEvent.removeWatcher(AppDiagnosticsRuntime.watcher); } catch (_) {} }
    AppDiagnosticsRuntime.watcher = undefined; AppDiagnosticsRuntime.holder = undefined;
  }
  static foreground(active: boolean): void {
    AppDiagnosticsRuntime.foregroundActive = active;
    if (AppDiagnosticsRuntime.sendTimer !== -1) clearTimeout(AppDiagnosticsRuntime.sendTimer);
    AppDiagnosticsRuntime.sendTimer = -1;
    if (!active) { try { if (AppDiagnosticsRuntime.path && AppDiagnosticsRuntime.readable) AppDiagnosticsRuntime.flush(); } catch (_) {} }
    else AppDiagnosticsRuntime.schedule();
    AppDiagnosticsRuntime.publish();
  }
  private static schedule(): void {
    if (!AppDiagnosticsRuntime.foregroundActive || !AppDiagnosticsRuntime.model.state.enabled || AppDiagnosticsRuntime.sendTimer !== -1) return;
    AppDiagnosticsRuntime.sendTimer = setTimeout((): void => {
      AppDiagnosticsRuntime.sendTimer = -1;
      AppDiagnosticsRuntime.pump().catch(() => {}).finally((): void => {
        if (AppDiagnosticsRuntime.foregroundActive && AppDiagnosticsRuntime.model.state.enabled && AppDiagnosticsRuntime.sendTimer === -1)
          AppDiagnosticsRuntime.sendTimer = setTimeout((): void => {
            AppDiagnosticsRuntime.sendTimer = -1; AppDiagnosticsRuntime.schedule();
          }, 5 * 60 * 1000);
      });
    }, 1000);
  }
  private static async pump(): Promise<void> {
    if (AppDiagnosticsRuntime.sending || !AppDiagnosticsRuntime.foregroundActive || !AppDiagnosticsRuntime.model.state.enabled || !AppDiagnosticsRuntime.readable) return;
    const epoch = AppDiagnosticsRuntime.generation;
    // Offline time never spends retries. Query only connectivity, not network identifiers or addresses.
    try { if (!await connection.hasDefaultNet()) return; } catch (_) { return; }
    if (epoch !== AppDiagnosticsRuntime.generation || AppDiagnosticsRuntime.sending || !AppDiagnosticsRuntime.foregroundActive ||
      !AppDiagnosticsRuntime.model.state.enabled || !AppDiagnosticsRuntime.readable) return;
    const environment: DiagnosticEnvironment = { version: BuildVersions.appVersion, buildNumber: BuildVersions.appBuild,
      sourceBuild: BuildVersions.appSourceSha256, product: String(BuildProfile.PRODUCT_NAME) === 'dev' ? 'dev' : 'stable', sdkApi: deviceInfo.sdkApiVersion };
    const before = JSON.stringify(AppDiagnosticsRuntime.model.state);
    const report = AppDiagnosticsRuntime.model.beginAttempt(Date.now(), util.generateRandomUUID(), environment);
    if (!report) {
      if (before !== JSON.stringify(AppDiagnosticsRuntime.model.state)) AppDiagnosticsRuntime.collected();
      return;
    }
    AppDiagnosticsRuntime.dirty = true;
    try { AppDiagnosticsRuntime.flush(); }
    catch (_) { AppDiagnosticsRuntime.model = new DailyDiagnostics(JSON.parse(before) as DailyDiagnosticState); AppDiagnosticsRuntime.publish(); return; }
    // Persist the UUID, immutable packet, slot and retry reservation before any network request.
    AppDiagnosticsRuntime.sending = true;
    let accepted = false;
    try { await AppDiagnosticsRuntime.reporter.submitDaily(report); accepted = true; } catch (_) {}
    finally {
      AppDiagnosticsRuntime.sending = false;
      if (epoch === AppDiagnosticsRuntime.generation) {
        AppDiagnosticsRuntime.model.complete(report.id, accepted, Date.now()); AppDiagnosticsRuntime.dirty = true;
        try { AppDiagnosticsRuntime.flush(); } catch (_) {}
        AppDiagnosticsRuntime.publish();
      }
    }
  }
  static dispose(): void {
    AppDiagnosticsRuntime.foreground(false); AppDiagnosticsRuntime.generation++;
    if (AppDiagnosticsRuntime.saveTimer !== -1) clearTimeout(AppDiagnosticsRuntime.saveTimer);
    AppDiagnosticsRuntime.saveTimer = -1;
    AppDiagnosticsRuntime.stopObservers(); AppDiagnosticsRuntime.reporter.dispose();
    AppDiagnosticsRuntime.path = ''; AppDiagnosticsRuntime.model = new DailyDiagnostics();
    AppDiagnosticsRuntime.readable = true; AppDiagnosticsRuntime.storageError = false; AppDiagnosticsRuntime.dirty = false;
    AppDiagnosticsRuntime.reporter = new FeedbackReporter();
  }
}
