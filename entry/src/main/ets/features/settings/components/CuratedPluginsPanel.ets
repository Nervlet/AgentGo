import { PluginService } from '../../../core/application/PluginService';
import { ApplicationIntegrations } from '../../../core/application/ApplicationIntegrations';
import { CuratedPluginBlocker, CuratedPluginState } from '../../../core/plugins/CuratedPluginModels';
import { TaskSession } from '../../../core/workspace/WorkbenchModels';
import { ComponentMetrics } from '../../../shared/model/ComponentMetrics';
import { BuiltinPluginDetail } from './BuiltinPluginDetail';
import { SettingsRow } from './SettingsRow';

class PluginReadFailure {
  id: string = '';
  message: string = '';
}
class PluginActionFailure extends PluginReadFailure {
  action: 'install' | 'configure' = 'install';
  enabled: boolean = false;
  noSandbox?: boolean;
}

/** Uses the catalog device context; hidden panels never start remote reads. */
@Component
export struct CuratedPluginsPanel {
  @Prop @Watch('contextChanged') targetId: string = '';
  @Prop @Watch('contextChanged') visible: boolean = true;
  onBusyChanged: (busy: boolean) => void = (_busy: boolean): void => {};
  @Prop detailId: string = '';
  onOpen: (id: string) => void = (_id: string): void => {};
  @Prop tasks: TaskSession[] = [];
  onOpenTask: (target: string, sessionId: string) => void = (_target: string, _sessionId: string): void => {};
  private loadedTarget: string = '';
  @State private states: CuratedPluginState[] = [];
  @State private loading: boolean = false;
  @State private working: string = '';
  @State private readFailures: PluginReadFailure[] = [];
  @State private actionFailures: PluginActionFailure[] = [];
  @StorageProp('appAccentColor') private accent: string = '#355ADB';
  private active: boolean = false;
  private generation: number = 0;
  private timer: number = -1;
  private stopWatching?: () => void;
  aboutToAppear(): void {
    this.active = true;
    this.stopWatching = PluginService.subscribe((snapshot): void => {
      const target = snapshot.targetId, state = snapshot.curated;
      if (this.active && target === this.targetId && state) {
        this.states = this.states.filter((value: CuratedPluginState): boolean => value.id !== state.id).concat([state]);
        this.readFailures = this.readFailures.filter((value: PluginReadFailure): boolean => value.id !== state.id);
      }
    });
    this.contextChanged();
  }
  aboutToDisappear(): void {
    this.active = false; this.generation++;
    if (this.timer >= 0) clearTimeout(this.timer);
    this.timer = -1; this.stopWatching?.(); this.onBusyChanged(false);
  }
  private contextChanged(): void {
    if (!this.active) return;
    this.generation++;
    if (this.timer >= 0) clearTimeout(this.timer);
    this.timer = -1; this.loading = false;
    if (this.loadedTarget !== this.targetId) { this.loadedTarget = this.targetId; this.states = []; this.readFailures = []; this.actionFailures = []; }
    if (this.visible && this.targetId) this.refresh();
  }
  private state(id: string): CuratedPluginState | undefined { return this.states.find((state: CuratedPluginState): boolean => state.id === id); }
  private pending(state?: CuratedPluginState): boolean { return !!state && ['downloading', 'installing', 'verifying', 'waiting'].includes(state.state); }
  private readFailure(id: string): PluginReadFailure | undefined { return this.readFailures.find((value: PluginReadFailure): boolean => value.id === id); }
  private actionFailure(id: string): PluginActionFailure | undefined { return this.actionFailures.find((value: PluginActionFailure): boolean => value.id === id); }
  private errorMessage(id: string): string {
    return this.readFailure(id)?.message || this.actionFailure(id)?.message || (this.pending(this.state(id)) ? '' : this.state(id)?.message ?? '');
  }
  private canConfigure(id: string): boolean { return !this.loading && !this.working && !this.readFailure(id) && !this.pending(this.state(id)); }
  private canRunAction(id: string): boolean {
    if (this.loading || this.working) return false;
    if (this.readFailure(id)) return true;
    if (this.pending(this.state(id))) return false;
    return this.actionFailure(id)?.action === 'configure' || !(id === 'browser-use' && this.state(id)?.rootUser && !this.state(id)?.noSandbox);
  }
  private async runAction(id: string): Promise<void> {
    if (!this.canRunAction(id)) return;
    if (this.readFailure(id)) { await this.refresh(); return; }
    const failed = this.actionFailure(id);
    if (failed?.action === 'configure') await this.configure(id, failed.enabled, failed.noSandbox);
    else await this.install(id);
  }
  private async refresh(): Promise<void> {
    const target = this.targetId, generation = ++this.generation;
    if (!this.active || !this.visible || !target) return;
    if (this.timer >= 0) clearTimeout(this.timer);
    this.timer = -1; this.loading = true;
    await Promise.all(['web-access', 'browser-use'].map(async (id: string): Promise<void> => {
      const before = this.state(id);
      try {
        const state = (await PluginService.get(id, target)).curated;
        if (!state) throw new Error('插件状态暂时不可用，请重试');
        if (!this.active || !this.visible || target !== this.targetId || generation !== this.generation) return;
        // A newer service event owns the state if it arrived during this read.
        if (before === this.state(id)) this.states = this.states.filter((value: CuratedPluginState): boolean => value.id !== id).concat([state]);
        this.readFailures = this.readFailures.filter((value: PluginReadFailure): boolean => value.id !== id);
      } catch (error) {
        if (this.active && this.visible && target === this.targetId && generation === this.generation && before === this.state(id))
          this.readFailures = this.readFailures.filter((value: PluginReadFailure): boolean => value.id !== id)
            .concat([{ id, message: (error as Error).message || '读取失败，请重试' }]);
      }
    }));
    if (!this.active || !this.visible || target !== this.targetId || generation !== this.generation) return;
    this.loading = false;
    if (this.states.some((state: CuratedPluginState): boolean => this.pending(state) && !this.readFailure(state.id)))
      this.timer = setTimeout((): void => { this.refresh(); }, 2000);
  }
  private async install(id: string): Promise<void> {
    const state = this.state(id); if (!this.visible || !this.targetId || !state || !this.canConfigure(id)) return;
    const target = this.targetId; this.working = id; this.onBusyChanged(true);
    this.actionFailures = this.actionFailures.filter((value: PluginActionFailure): boolean => value.id !== id);
    try { await ApplicationIntegrations.installPlugin(id, target, state.revision); }
    catch (error) {
      if (this.active && target === this.targetId) this.actionFailures = this.actionFailures.concat([
        { id, message: (error as Error).message || '安装失败，请重试', action: 'install', enabled: false }]);
    }
    finally { if (this.active) { this.working = ''; this.onBusyChanged(false); if (target === this.targetId) await this.refresh(); } }
  }
  private async configure(id: string, enabled: boolean, noSandbox?: boolean): Promise<void> {
    const state = this.state(id); if (!this.visible || !this.targetId || !state || !this.canConfigure(id)) return;
    const target = this.targetId; this.working = id; this.onBusyChanged(true);
    this.actionFailures = this.actionFailures.filter((value: PluginActionFailure): boolean => value.id !== id);
    try { await ApplicationIntegrations.configurePlugin(id, target, { enabled, noSandbox }, state.revision); }
    catch (error) {
      if (this.active && target === this.targetId) this.actionFailures = this.actionFailures.concat([
        { id, message: (error as Error).message || '保存失败，请重试', action: 'configure', enabled, noSandbox }]);
    }
    finally { if (this.active) { this.working = ''; this.onBusyChanged(false); if (target === this.targetId) await this.refresh(); } }
  }
  private label(id: string): string {
    const state = this.state(id);
    if (this.readFailure(id)) return this.loading ? '正在读取' : '读取失败';
    if (this.actionFailure(id)) return '操作失败';
    if (!state) return this.loading ? '正在读取' : this.targetId ? '待读取' : '未选择机器';
    if (state.state === 'waiting') return '等待任务';
    if (state.state === 'downloading') return '正在下载';
    if (state.state === 'verifying') return '正在校验';
    if (this.pending(state)) return '正在安装';
    if (state.state === 'interrupted') return '安装被中断';
    if (state.message) return '需要检查';
    if (!state.installed) return '未安装';
    return state.enabled ? '已启用' : '已停用';
  }
  private action(id: string): string {
    if (this.readFailure(id) || this.actionFailure(id)) return '重试';
    const state = this.state(id); if (!state || this.pending(state)) return '';
    if (state.message || state.state === 'interrupted') return '重试';
    if (!state.installed) return '安装并启用';
    return '';
  }
  private blockers(id: string): CuratedPluginBlocker[] { return this.state(id)?.blockingSessions ?? []; }
  private blockerTitle(blocker: CuratedPluginBlocker): string {
    return this.tasks.find((task: TaskSession): boolean => task.id === blocker.sessionId)?.title || blocker.title;
  }
  private openBlocker(sessionId: string): void {
    if (this.states.some((state: CuratedPluginState): boolean => state.blockingSessions?.some((blocker: CuratedPluginBlocker): boolean => blocker.sessionId === sessionId)))
      this.onOpenTask(this.targetId, sessionId);
  }
  @Builder private detail(id: string) {
    Column({ space: ComponentMetrics.spaceSm }) {
      BuiltinPluginDetail({ detailId: 'curated-detail-' + id, title: id === 'web-access' ? 'Web Access' : 'Browser Use',
        description: id === 'web-access' ? '搜索网页并提取正文。' : '在远程浏览器中操作网页。',
        details: (id === 'web-access' ? '提供方：Nico Bailon。' : '提供方：Browser Use，按会话保留登录状态。') +
          '运行在所选 SSH 机器，手机助手也可调用。更新随 AgentGo 自动完成。',
        status: this.label(id), progress: this.pending(this.state(id)) ? this.state(id)?.message ?? '' : '',
        showSwitch: this.state(id)?.installed ?? false, switchOn: this.state(id)?.enabled ?? false,
        canToggle: this.canConfigure(id), toggleId: 'curated-toggle-' + id, toggleLabel: '在所选机器启用 ' + id,
        onToggle: (value: boolean): void => { this.configure(id, value); },
        actionId: 'curated-install-' + id, actionLabel: this.action(id),
        canAct: this.canRunAction(id),
        onAction: (): void => { this.runAction(id); }, error: this.errorMessage(id) })
      ForEach(this.blockers(id), (blocker: CuratedPluginBlocker) => {
        Button({ type: ButtonType.Normal }) {
          Row({ space: ComponentMetrics.spaceSm }) {
            Text(this.blockerTitle(blocker)).fontSize(ComponentMetrics.typeCaption).lineHeight(ComponentMetrics.lineCaption)
              .fontColor($r('app.color.text_primary')).layoutWeight(1).maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
            Text('查看任务').fontSize(ComponentMetrics.typeCaption).fontColor(this.accent)
          }.width('100%')
        }.id('curated-blocker-' + id + '-' + blocker.sessionId).width('100%').constraintSize({ minHeight: ComponentMetrics.touchSize })
          .backgroundColor(Color.Transparent).accessibilityText('查看占用 ' + id + ' 的任务：' + this.blockerTitle(blocker))
          .onClick((): void => { this.openBlocker(blocker.sessionId); })
      }, (blocker: CuratedPluginBlocker): string => blocker.sessionId)
      if (id === 'browser-use' && this.state(id)?.rootUser) {
        Row({ space: ComponentMetrics.spaceSm }) {
          Checkbox({ name: 'no-sandbox' }).id('curated-browser-no-sandbox').select(this.state(id)?.noSandbox ?? false)
            .width(ComponentMetrics.touchSize).height(ComponentMetrics.touchSize).enabled(this.canConfigure(id))
            .accessibilityText('允许 root 用户在没有 Chrome 沙箱的情况下运行浏览器')
            .onChange((value: boolean): void => { this.configure(id, this.state(id)?.enabled ?? false, value); })
          Text('此连接使用 root，需允许无沙箱运行。建议改用普通用户。')
            .fontSize(ComponentMetrics.typeCaption).lineHeight(ComponentMetrics.lineCaption).fontColor($r('app.color.text_secondary')).layoutWeight(1)
        }.width('100%')
      }
    }.width('100%').alignItems(HorizontalAlign.Start)
  }
  @Builder private row(id: string) {
    SettingsRow({ rowId: 'curated-plugin-' + id, pluginId: id, title: id === 'web-access' ? 'Web Access' : 'Browser Use',
      description: id === 'web-access' ? '搜索网页与读取正文' : '在浏览器中操作网页', status: this.label(id),
      tone: this.errorMessage(id) ? 'warning' : 'neutral', available: !this.working, onOpen: (): void => this.onOpen(id) })
  }
  build() {
    Column() {
      if (this.detailId === 'web-access' || this.detailId === 'browser-use') this.detail(this.detailId)
      else {
        this.row('web-access')
        this.row('browser-use')
      }
    }.id('curated-plugins-panel').width('100%').alignItems(HorizontalAlign.Start)
  }
}
