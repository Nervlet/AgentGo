import { HostProfile } from '../../../core/ssh/HostProfile';
import { PluginService } from '../../../core/application/PluginService';
import { ApplicationIntegrations } from '../../../core/application/ApplicationIntegrations';
import { CuratedPluginBlocker, CuratedPluginState } from '../../../core/plugins/CuratedPluginModels';
import { TaskSession } from '../../../core/workspace/WorkbenchModels';
import { ComponentMetrics } from '../../../shared/model/ComponentMetrics';
import { BuiltinPluginCard } from './BuiltinPluginCard';

/** Kept mounted with the settings catalog so resizing preserves the selected host. */
@Component
export struct CuratedPluginsPanel {
  @Prop @Watch('hostsChanged') hosts: HostProfile[] = [];
  @Prop viewportWidth: number = 680;
  @Prop tasks: TaskSession[] = [];
  onOpenTask: (target: string, sessionId: string) => void = (_target: string, _sessionId: string): void => {};
  @State private target: string = '';
  @State private states: CuratedPluginState[] = [];
  @State private loading: boolean = false;
  @State private working: string = '';
  @State private error: string = '';
  @StorageProp('appAccentColor') private accent: string = '#355ADB';
  private active: boolean = false;
  private generation: number = 0;
  private timer: number = -1;
  private stopWatching?: () => void;
  aboutToAppear(): void {
    this.active = true;
    this.stopWatching = PluginService.subscribe((snapshot): void => {
      const target = snapshot.targetId, state = snapshot.curated;
      if (this.active && target === this.target && state) this.states = this.states.filter((value: CuratedPluginState): boolean => value.id !== state.id).concat([state]);
    });
    this.hostsChanged();
  }
  aboutToDisappear(): void { this.active = false; this.generation++; if (this.timer >= 0) clearTimeout(this.timer); this.stopWatching?.(); }
  private availableHosts(): HostProfile[] { return this.hosts.filter((host: HostProfile): boolean => !host.removed); }
  private options(): SelectOption[] { return this.availableHosts().map((host: HostProfile): SelectOption => ({ value: host.name + ' · SSH' })); }
  private index(): number { return this.availableHosts().findIndex((host: HostProfile): boolean => host.id === this.target); }
  private hostsChanged(): void {
    if (!this.active) return;
    if (!this.availableHosts().some((host: HostProfile): boolean => host.id === this.target)) {
      this.target = this.availableHosts()[0]?.id ?? ''; this.states = []; this.error = '';
    }
    this.refresh();
  }
  private select(index: number): void {
    const host = this.availableHosts()[index]; if (!host || host.id === this.target) return;
    this.target = host.id; this.states = []; this.error = ''; this.refresh();
  }
  private state(id: string): CuratedPluginState | undefined { return this.states.find((state: CuratedPluginState): boolean => state.id === id); }
  private pending(state?: CuratedPluginState): boolean { return !!state && ['downloading', 'installing', 'verifying', 'waiting'].includes(state.state); }
  private async refresh(): Promise<void> {
    const target = this.target, generation = ++this.generation;
    if (!target) { this.states = []; return; }
    this.loading = true;
    try {
      const values = await Promise.all(['web-access', 'browser-use'].map(async (id: string): Promise<CuratedPluginState> => (await PluginService.get(id, target)).curated!));
      if (!this.active || generation !== this.generation) return;
      this.states = values;
    } catch (error) { if (this.active && generation === this.generation) this.error = (error as Error).message; }
    finally {
      if (this.active && generation === this.generation) {
        this.loading = false;
        if (this.states.some((state: CuratedPluginState): boolean => this.pending(state))) {
          if (this.timer >= 0) clearTimeout(this.timer);
          this.timer = setTimeout((): void => { this.refresh(); }, 2000);
        }
      }
    }
  }
  private async install(id: string): Promise<void> {
    const state = this.state(id); if (!state || this.working || this.pending(state)) return;
    const target = this.target; this.working = id; this.error = '';
    try { await ApplicationIntegrations.installPlugin(id, target, state.revision); }
    catch (error) { if (this.active && target === this.target) this.error = (error as Error).message; }
    finally { if (this.active) { this.working = ''; if (target === this.target) this.refresh(); } }
  }
  private async configure(id: string, enabled: boolean, noSandbox?: boolean): Promise<void> {
    const state = this.state(id); if (!state || this.working || this.pending(state)) return;
    const target = this.target; this.working = id; this.error = '';
    try { await ApplicationIntegrations.configurePlugin(id, target, { enabled, noSandbox }, state.revision); }
    catch (error) { if (this.active && target === this.target) this.error = (error as Error).message; }
    finally { if (this.active) { this.working = ''; if (target === this.target) this.refresh(); } }
  }
  private label(id: string): string {
    const state = this.state(id);
    if (!state) return this.loading ? '正在读取' : this.target ? '待读取' : '未选择机器';
    if (this.pending(state)) return state.message || '正在安装';
    if (state.state === 'interrupted') return '安装被中断';
    if (!state.installed) return '未安装';
    return state.enabled ? '已启用' : '已停用';
  }
  private action(id: string): string {
    const state = this.state(id); if (!state || this.pending(state)) return '';
    if (state.message || state.state === 'interrupted') return '重试';
    if (!state.installed) return '安装';
    return '';
  }
  private blockers(id: string): CuratedPluginBlocker[] { return this.state(id)?.blockingSessions ?? []; }
  private blockerTitle(blocker: CuratedPluginBlocker): string {
    return this.tasks.find((task: TaskSession): boolean => task.id === blocker.sessionId)?.title || blocker.title;
  }
  private openBlocker(sessionId: string): void {
    if (this.states.some((state: CuratedPluginState): boolean => state.blockingSessions?.some((blocker: CuratedPluginBlocker): boolean => blocker.sessionId === sessionId)))
      this.onOpenTask(this.target, sessionId);
  }
  @Builder private card(id: string) {
    Column({ space: ComponentMetrics.spaceSm }) {
      BuiltinPluginCard({ pluginId: id, cardId: 'curated-plugin-' + id, title: id === 'web-access' ? 'Web Access' : 'Browser Use',
        scope: '精选第三方 · ' + (id === 'web-access' ? 'Nico Bailon' : 'Browser Use'),
        description: id === 'web-access' ? '搜索网页、提取正文并分页读取结果。' : '操作本地无头浏览器，按会话保留登录状态。',
        status: this.label(id), tone: this.state(id)?.message ? 'warning' : this.state(id)?.enabled ? 'success' : 'neutral',
        showSwitch: this.state(id)?.installed ?? false, switchOn: this.state(id)?.enabled ?? false,
        canToggle: !this.loading && !this.working && !this.pending(this.state(id)), toggleId: 'curated-toggle-' + id, toggleLabel: '在所选机器启用 ' + id,
        onToggle: (value: boolean): void => { this.configure(id, value); },
        actionId: 'curated-install-' + id, actionLabel: this.action(id), actionDescription: this.action(id) + '到所选 SSH 机器',
        canAct: !this.loading && !this.working && !(id === 'browser-use' && this.state(id)?.rootUser && !this.state(id)?.noSandbox),
        onAction: (): void => { this.install(id); }, error: this.pending(this.state(id)) ? '' : this.state(id)?.message ?? '' })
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
            .width(ComponentMetrics.touchSize).height(ComponentMetrics.touchSize).enabled(!this.working && !this.pending(this.state(id)))
            .accessibilityText('允许 root 用户在没有 Chrome 沙箱的情况下运行浏览器')
            .onChange((value: boolean): void => { this.configure(id, this.state(id)?.enabled ?? false, value); })
          Text('此连接使用 root。建议改用普通用户；继续使用 root 需允许浏览器无沙箱运行。')
            .fontSize(ComponentMetrics.typeCaption).lineHeight(ComponentMetrics.lineCaption).fontColor($r('app.color.text_secondary')).layoutWeight(1)
        }.width('100%')
      }
    }.width('100%').alignItems(HorizontalAlign.Start)
  }
  build() {
    Column({ space: ComponentMetrics.spaceMd }) {
      Text('精选第三方插件').fontSize(ComponentMetrics.typeLabel).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary')).width('100%')
      if (this.availableHosts().length) {
        Flex({ wrap: FlexWrap.Wrap, alignItems: ItemAlign.Center }) {
          Text('运行位置').fontSize(ComponentMetrics.typeCaption).fontColor($r('app.color.text_secondary')).margin({ right: ComponentMetrics.spaceSm })
          Select(this.options()).id('curated-plugin-target').selected(this.index()).value(this.options()[this.index()]?.value ?? '选择 SSH 机器')
            .font({ size: ComponentMetrics.typeCaption }).fontColor($r('app.color.text_primary')).height(ComponentMetrics.touchSize)
            .backgroundColor(Color.Transparent).enabled(!this.working).onSelect((index: number): void => this.select(index))
        }.width('100%')
        Text('手机助手与这台机器上的项目会话均可使用。安装后立即启用，更新随 AgentGo 自动完成。')
          .fontSize(ComponentMetrics.typeCaption).lineHeight(ComponentMetrics.lineCaption).fontColor($r('app.color.text_secondary')).width('100%')
      } else {
        Text('请先添加 SSH 连接。插件在所选机器运行，手机通过 MCP 使用。').fontSize(ComponentMetrics.typeCaption)
          .lineHeight(ComponentMetrics.lineCaption).fontColor($r('app.color.text_secondary')).width('100%')
      }
      if (this.error) {
        Text(this.error).fontSize(ComponentMetrics.typeCaption).lineHeight(ComponentMetrics.lineCaption).fontColor($r('app.color.error_color')).width('100%')
        Button('重新读取', { type: ButtonType.Normal }).height(ComponentMetrics.touchSize).backgroundColor(Color.Transparent).fontColor(this.accent)
          .enabled(!this.loading).onClick((): void => { this.error = ''; this.refresh(); })
      }
      GridRow({ columns: this.viewportWidth >= 680 ? 2 : 1, gutter: ComponentMetrics.spaceMd }) {
        GridCol() { this.card('web-access') }
        GridCol() { this.card('browser-use') }
      }.width('100%')
    }.id('curated-plugins-panel').width('100%').alignItems(HorizontalAlign.Start)
  }
}
