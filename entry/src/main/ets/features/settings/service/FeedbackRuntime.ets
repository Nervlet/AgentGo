import { localized } from '../../../shared/i18n/Localization';
import { common } from '@kit.AbilityKit';
import { deviceInfo } from '@kit.BasicServicesKit';
import { AgentRuntime, AgentView, AgentViewListener } from '../../../core/agent/AgentRuntime';
import { LocalAgentRuntime } from '../../../core/agent/local/LocalAgentRuntime';
import { BuildVersions } from '../model/BuildVersions';
import { FeedbackDraft } from '../model/FeedbackDraft';
import { FeedbackDiagnosticHistory, FeedbackIncident, FeedbackSource, feedbackErrorSummary } from '../model/FeedbackDiagnostics';
import { FeedbackDraftStore } from './FeedbackDraftStore';
import { FeedbackReporter } from './FeedbackReporter';
import { FeedbackReceiptStore } from './FeedbackReceiptStore';

interface FeedbackConnection { signature: string; id: string; }

export class FeedbackRuntime {
  private static context?: common.UIAbilityContext;
  private static history: FeedbackDiagnosticHistory = new FeedbackDiagnosticHistory();
  private static localListener?: AgentViewListener;
  private static remoteListener?: AgentViewListener;
  private static editing: boolean = false;
  private static reporter: FeedbackReporter = new FeedbackReporter();
  private static receipts?: FeedbackReceiptStore;
  private static connections: Map<string, FeedbackConnection> = new Map();
  private static connectionSequence: number = 0;
  static configure(context: common.UIAbilityContext): void {
    if (FeedbackRuntime.context) return;
    FeedbackRuntime.context = context;
    FeedbackRuntime.receipts = new FeedbackReceiptStore(context);
    FeedbackRuntime.localListener = (view: AgentView): void => FeedbackRuntime.observe(view, '手机 Agent');
    FeedbackRuntime.remoteListener = (view: AgentView): void => FeedbackRuntime.observe(view, '远程 Agent');
    LocalAgentRuntime.manager().subscribe(FeedbackRuntime.localListener);
    AgentRuntime.manager().subscribe(FeedbackRuntime.remoteListener);
  }
  static dispose(): void {
    if (FeedbackRuntime.localListener) LocalAgentRuntime.manager().unsubscribe(FeedbackRuntime.localListener);
    if (FeedbackRuntime.remoteListener) AgentRuntime.manager().unsubscribe(FeedbackRuntime.remoteListener);
    FeedbackRuntime.localListener = undefined; FeedbackRuntime.remoteListener = undefined;
    FeedbackRuntime.context = undefined; FeedbackRuntime.editing = false;
    FeedbackRuntime.history = new FeedbackDiagnosticHistory();
    FeedbackRuntime.reporter.dispose(); FeedbackRuntime.reporter = new FeedbackReporter();
    FeedbackRuntime.receipts = undefined;
    FeedbackRuntime.connections.clear();
  }
  static editorActive(active: boolean): void { FeedbackRuntime.editing = active; }
  private static observe(view: AgentView, source: FeedbackSource): void {
    if (!view.connectionError) FeedbackRuntime.connections.delete(source + ':' + view.taskId);
    else FeedbackRuntime.connectionKey(view.taskId, source, view.connectionError);
    const error = view.snapshot?.lastError;
    FeedbackRuntime.history.observe(view.taskId, source, view.error, error?.message === view.error ? error.code : '', view.connected, Date.now(), view.modelId);
  }
  static sentKeys(): string[] { return FeedbackRuntime.receipts?.keys() ?? []; }
  static connectionKey(taskId: string, source: FeedbackSource, message: string): string {
    if (!message) return '';
    const key = source + ':' + taskId, signature = feedbackErrorSummary(message);
    let current = FeedbackRuntime.connections.get(key);
    if (!current || current.signature !== signature) {
      current = { signature, id: taskId + ':connection:' + Date.now() + ':' + (++FeedbackRuntime.connectionSequence) };
      FeedbackRuntime.connections.set(key, current);
    }
    return current.id;
  }
  static async reportError(taskId: string, source: FeedbackSource, message: string, connected: boolean, code: string, modelId: string, reportId: string): Promise<string> {
    if (!FeedbackRuntime.context || !message.trim()) return Promise.reject(new Error(localized($r('app.string.settings_no_errors_available_to_report_96'))));
    if (!reportId.startsWith(taskId + ':')) throw new Error(localized($r('app.string.settings_the_session_for_this_report_has_changed_reopen_the_error_details_97')));
    if (FeedbackRuntime.receipts?.has(reportId)) return localized($r('app.string.settings_this_issue_has_already_been_reported_90'));
    FeedbackRuntime.history.observe(taskId, source, message, code, connected, Date.now(), modelId);
    const incidents = FeedbackRuntime.history.recent(taskId).filter((item: FeedbackIncident): boolean => item.source === source);
    const incident = incidents[incidents.length - 1];
    if (!incident) return Promise.reject(new Error(localized($r('app.string.settings_no_errors_available_to_report_96'))));
    const result = await FeedbackRuntime.reporter.submit(reportId, incident, FeedbackRuntime.diagnostics(taskId));
    const saved = FeedbackRuntime.receipts?.remember(reportId);
    return saved ? result : localized($r('app.string.settings_diagnostics_submitted_but_the_local_feedback_status_was_not_saved_98'));
  }
  static diagnostics(taskId: string = ''): string {
    const lines: string[] = [localized($r('app.string.settings_collected_at_99')) + new Date().toISOString(),
      'AgentGo：' + BuildVersions.appVersion + ' (' + BuildVersions.appBuild + ')',
      localized($r('app.string.settings_on_device_pi_100')) + BuildVersions.mobilePiDurable, localized($r('app.string.settings_expected_remote_runtime_101')) + BuildVersions.remoteRuntime,
      localized($r('app.string.settings_system_102')) + deviceInfo.osFullName, 'API：' + deviceInfo.sdkApiVersion, localized($r('app.string.settings_device_type_103')) + deviceInfo.deviceType];
    const incidents = FeedbackRuntime.history.recent(taskId);
    lines.push('', localized($r('app.string.settings_recent_errors_recorded_during_this_app_run_104')));
    if (incidents.length === 0) lines.push(localized($r('app.string.settings_no_records_please_add_the_steps_you_took_105')));
    incidents.forEach((item: FeedbackIncident): void => {
      lines.push(localized($r('app.string.settings_recorded_at_106')) + new Date(item.occurredAt).toISOString() + ' · ' + (item.source === '手机 Agent' ? localized($r('app.string.settings_on_device_agent_24')) : item.source === '远程 Agent' ? localized($r('app.string.settings_remote_agent_25')) : localized($r('app.string.settings_chat_history_26'))) + ' · ' + item.category,
        localized($r('app.string.settings_error_code_107')) + item.code, localized($r('app.string.settings_error_summary_108')) + item.summary,
        localized($r('app.string.settings_engine_service_connection_109')) + (item.connected ? localized($r('app.string.settings_connected_110')) : localized($r('app.string.settings_disconnected_111'))));
      if (item.modelId) lines.push(localized($r('app.string.settings_model_112')) + item.modelId);
    });
    return lines.join('\n').slice(0, 6000);
  }
  static prepare(message: string, taskId: string = '', open: boolean = false): FeedbackDraft {
    if (!FeedbackRuntime.context) throw new Error(localized($r('app.string.settings_feedback_service_is_not_ready_87')));
    if (FeedbackRuntime.editing) throw new Error(localized($r('app.string.settings_feedback_is_already_open_continue_editing_there_the_existing_draf_113')));
    const store = new FeedbackDraftStore(FeedbackRuntime.context), draft = store.load();
    const text = message.trim();
    if (!draft.message.trim()) draft.message = text || localized($r('app.string.settings_i_encountered_an_issue_while_using_the_app_please_help_investigat_114'));
    else if (text && !draft.message.split('\n\n').includes(text)) {
      if (draft.message.length + text.length + 2 <= 2000) draft.message += '\n\n' + text;
      else throw new Error(localized($r('app.string.settings_the_feedback_draft_is_near_the_length_limit_edit_it_in_feedback_a_115')));
    }
    draft.diagnostics = FeedbackRuntime.diagnostics(taskId);
    draft.updatedAt = Date.now(); store.save(draft);
    if (open) AppStorage.setOrCreate('feedbackOpenRequest', (AppStorage.get<number>('feedbackOpenRequest') ?? 0) + 1);
    return draft;
  }
}
