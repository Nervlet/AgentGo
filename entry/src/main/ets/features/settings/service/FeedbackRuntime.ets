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
    if (!FeedbackRuntime.context || !message.trim()) return Promise.reject(new Error('暂时没有可反馈的错误'));
    if (!reportId.startsWith(taskId + ':')) throw new Error('反馈所属会话已变化，请重新打开错误详情');
    if (FeedbackRuntime.receipts?.has(reportId)) return '这条问题已反馈';
    FeedbackRuntime.history.observe(taskId, source, message, code, connected, Date.now(), modelId);
    const incidents = FeedbackRuntime.history.recent(taskId).filter((item: FeedbackIncident): boolean => item.source === source);
    const incident = incidents[incidents.length - 1];
    if (!incident) return Promise.reject(new Error('暂时没有可反馈的错误'));
    const result = await FeedbackRuntime.reporter.submit(reportId, incident, FeedbackRuntime.diagnostics(taskId));
    const saved = FeedbackRuntime.receipts?.remember(reportId);
    return saved ? result : '诊断信息已提交，但本机反馈状态未保存';
  }
  static diagnostics(taskId: string = ''): string {
    const lines: string[] = ['采集时间：' + new Date().toISOString(),
      'AgentGo：' + BuildVersions.appVersion + ' (' + BuildVersions.appBuild + ')',
      '手机 Pi：' + BuildVersions.mobilePiDurable, '预期远端运行包：' + BuildVersions.remoteRuntime,
      '系统：' + deviceInfo.osFullName, 'API：' + deviceInfo.sdkApiVersion, '设备类型：' + deviceInfo.deviceType];
    const incidents = FeedbackRuntime.history.recent(taskId);
    lines.push('', '本次应用运行期间记录的最近错误：');
    if (incidents.length === 0) lines.push('暂无记录；请补充操作步骤。');
    incidents.forEach((item: FeedbackIncident): void => {
      lines.push('记录时间：' + new Date(item.occurredAt).toISOString() + ' · ' + item.source + ' · ' + item.category,
        '错误码：' + item.code, '错误摘要：' + item.summary,
        '引擎/服务连接：' + (item.connected ? '已连接' : '未连接'));
      if (item.modelId) lines.push('模型：' + item.modelId);
    });
    return lines.join('\n').slice(0, 6000);
  }
  static prepare(message: string, taskId: string = '', open: boolean = false): FeedbackDraft {
    if (!FeedbackRuntime.context) throw new Error('反馈服务尚未就绪');
    if (FeedbackRuntime.editing) throw new Error('反馈页已打开，请在页面中继续编辑，现有草稿未改动');
    const store = new FeedbackDraftStore(FeedbackRuntime.context), draft = store.load();
    const text = message.trim();
    if (!draft.message.trim()) draft.message = text || '使用过程中遇到问题，请协助排查。';
    else if (text && !draft.message.split('\n\n').includes(text)) {
      if (draft.message.length + text.length + 2 <= 2000) draft.message += '\n\n' + text;
      else throw new Error('现有反馈草稿已接近字数上限，请在反馈页整理后重试');
    }
    draft.diagnostics = FeedbackRuntime.diagnostics(taskId);
    draft.updatedAt = Date.now(); store.save(draft);
    if (open) AppStorage.setOrCreate('feedbackOpenRequest', (AppStorage.get<number>('feedbackOpenRequest') ?? 0) + 1);
    return draft;
  }
}
