import { ApplicationIntegrations } from '../../../core/application/ApplicationIntegrations';
import { McpService, McpServerInfo } from '../../../core/mcp/McpService';
import { ComponentMetrics } from '../../../shared/model/ComponentMetrics';
import { FormField } from '../../../shared/components/FormField';
import { FormAction } from '../../../shared/components/FormAction';
import { WorkbenchIcon } from '../../../shared/components/WorkbenchIcon';
import { EditorStatus } from '../../../shared/model/EditorStatus';
import { SettingsHeader } from './SettingsHeader';

@Component
export struct McpPage {
  @Prop rootBackVisible: boolean = true;
  @Prop @Watch('requestLeave') leaveRequest: number = 0;
  onClose: () => void = (): void => {};
  onEditorState: (status: EditorStatus) => void = (_status: EditorStatus): void => {};
  onLeaveAllowed: () => void = (): void => {};
  onLeaveCancelled: () => void = (): void => {};
  @State private servers: McpServerInfo[] = [];
  @State private editing: boolean = false;
  @State private serverId: string = '';
  @State private name: string = '';
  @State private url: string = '';
  @State private token: string = '';
  @State private serverEnabled: boolean = true;
  @State private clearToken: boolean = false;
  @State private hasToken: boolean = false;
  @State private busy: boolean = false;
  @State private error: string = '';
  @State private confirmLeave: boolean = false;
  @State private confirmDelete: boolean = false;
  private revision: string = '';
  private saved: string = '';
  private externalLeave: boolean = false;
  private stop?: () => void;
  private active: boolean = true;
  aboutToAppear(): void { this.active = true; this.reload(); this.stop = McpService.manager().subscribe(() => { this.reload(); }); }
  aboutToDisappear(): void { this.active = false; this.stop?.(); this.token = ''; this.onEditorState({ dirty: false, busy: false }); }
  private async reload(): Promise<void> {
    try { const servers = await McpService.manager().list(); if (this.active) this.servers = servers; }
    catch (error) { if (this.active) this.error = (error as Error).message; }
  }
  private snapshot(): string { return JSON.stringify([this.name, this.url, this.serverEnabled, this.clearToken]); }
  private dirty(): boolean { return this.editing && (!!this.token || this.snapshot() !== this.saved); }
  private report(): void { this.onEditorState({ dirty: this.dirty(), busy: this.busy }); }
  private open(server?: McpServerInfo): void {
    this.serverId = server?.id ?? ''; this.name = server?.name ?? ''; this.url = server?.url ?? '';
    this.serverEnabled = server?.enabled ?? true; this.revision = server?.revision ?? ''; this.hasToken = server?.hasToken ?? false;
    this.clearToken = false; this.token = ''; this.error = ''; this.confirmDelete = false; this.editing = true; this.saved = this.snapshot(); this.report();
  }
  private requestLeave(): void { this.leave(true); }
  private leave(external: boolean = false): void {
    if (this.busy) { if (external) this.onLeaveCancelled(); return; }
    this.externalLeave = external;
    if (this.dirty()) { this.confirmLeave = true; return; }
    this.finishLeave();
  }
  private finishLeave(): void {
    this.confirmLeave = false; this.token = '';
    if (this.externalLeave) this.onLeaveAllowed();
    else if (this.editing) { this.editing = false; this.error = ''; this.report(); }
    else this.onClose();
  }
  private async save(): Promise<void> {
    this.busy = true; this.error = ''; this.report();
    try {
      await ApplicationIntegrations.saveMcp({ id: this.serverId || undefined, name: this.name, url: this.url, enabled: this.serverEnabled,
        token: this.token || undefined, clearToken: this.clearToken, revision: this.revision || undefined });
      this.token = ''; this.editing = false; await this.reload();
    } catch (error) { this.error = (error as Error).message; }
    finally { this.busy = false; this.report(); }
  }
  private async remove(): Promise<void> {
    this.busy = true; this.report();
    try { await ApplicationIntegrations.removeMcp(this.serverId, this.revision); this.editing = false; this.token = ''; await this.reload(); }
    catch (error) { this.error = (error as Error).message; }
    finally { this.busy = false; this.confirmDelete = false; this.report(); }
  }
  build() {
    Column() {
      SettingsHeader({ title: this.editing ? this.serverId ? '编辑 MCP 服务' : '添加 MCP 服务' : 'MCP 服务',
        backVisible: this.editing || this.rootBackVisible, onBack: () => this.leave() })
      Scroll() {
        Column({ space: ComponentMetrics.spaceLg }) {
          if (this.editing) {
            FormField({ fieldId: 'mcp-name', label: '名称', value: this.name, editable: !this.busy, limit: 60,
              onChange: (value: string) => { this.name = value; this.report(); } })
            FormField({ fieldId: 'mcp-url', label: '服务地址', value: this.url, placeholder: 'https://example.com/mcp', editable: !this.busy,
              helper: 'Streamable HTTP 地址；令牌单独填写。', onChange: (value: string) => { this.url = value; this.report(); } })
            FormField({ fieldId: 'mcp-token', identity: this.serverId, label: '访问令牌（可选）', value: this.token, secret: true, limit: 16000, editable: !this.busy,
              helper: this.hasToken ? '已保存；留空保留当前令牌。' : '公开服务可留空。需要 OAuth 的服务暂请使用其访问令牌。',
              onChange: (value: string) => { this.token = value; this.report(); } })
            if (this.hasToken) {
              Row() {
                Text('清除已保存的令牌').layoutWeight(1).fontSize(ComponentMetrics.typeBody).fontColor($r('app.color.text_secondary'))
                Toggle({ type: ToggleType.Switch, isOn: this.clearToken }).enabled(!this.busy).onChange((value: boolean) => { this.clearToken = value; this.report(); })
              }.constraintSize({ minHeight: ComponentMetrics.touchSize })
            }
            Row() {
              Text('启用').layoutWeight(1).fontSize(ComponentMetrics.typeLabel).fontColor($r('app.color.text_primary'))
              Toggle({ type: ToggleType.Switch, isOn: this.serverEnabled }).enabled(!this.busy).onChange((value: boolean) => { this.serverEnabled = value; this.report(); })
            }.constraintSize({ minHeight: ComponentMetrics.touchSize })
            Text('保存后，下一次全局 Agent 任务可发现并调用此服务。').fontSize(ComponentMetrics.typeCaption).fontColor($r('app.color.text_secondary'))
            FormAction({ actionId: 'mcp-save', label: '保存', primary: true, available: this.dirty(), busy: this.busy, onAction: () => { this.save(); } })
            if (this.serverId) FormAction({ label: '删除服务', quiet: true, destructive: true, available: !this.busy, onAction: () => { this.confirmDelete = true; } })
            if (this.confirmDelete) {
              Text('移除本机的 MCP 配置和令牌，远程服务与数据保留。').fontSize(ComponentMetrics.typeBody).fontColor($r('app.color.text_primary'))
              Row({ space: ComponentMetrics.spaceSm }) {
                FormAction({ label: '取消', onAction: () => { this.confirmDelete = false; } })
                FormAction({ label: '确认删除', destructive: true, busy: this.busy, onAction: () => { this.remove(); } })
              }
            }
          } else {
            Text('全局 Agent').fontSize(ComponentMetrics.typeLabel).fontColor($r('app.color.text_primary')).fontWeight(FontWeight.Medium)
            ForEach(this.servers, (server: McpServerInfo) => {
              Button({ type: ButtonType.Normal }) {
                Row({ space: ComponentMetrics.spaceMd }) {
                  WorkbenchIcon({ name: 'server', iconSize: ComponentMetrics.iconAction })
                  Column({ space: ComponentMetrics.spaceXs }) {
                    Text(server.name).fontSize(ComponentMetrics.typeLabel).fontColor($r('app.color.text_primary')).maxLines(2)
                    Text(server.enabled ? '已启用 · 按需连接' : '已关闭').fontSize(ComponentMetrics.typeCaption).fontColor($r('app.color.text_secondary'))
                  }.layoutWeight(1).alignItems(HorizontalAlign.Start)
                  WorkbenchIcon({ name: 'chevron-right', iconSize: ComponentMetrics.iconInline })
                }.width('100%').padding(ComponentMetrics.surfaceInset)
              }.width('100%').padding(0).constraintSize({ minHeight: ComponentMetrics.touchSize }).borderRadius(ComponentMetrics.surfaceRadius)
                .backgroundColor($r('app.color.raised_background')).onClick(() => this.open(server))
            }, (server: McpServerInfo) => server.id)
            FormAction({ label: '添加服务', icon: 'plus', primary: true, onAction: () => this.open() })
            Divider().color($r('app.color.component_border'))
            Text('远程项目 Agent').fontSize(ComponentMetrics.typeLabel).fontColor($r('app.color.text_primary')).fontWeight(FontWeight.Medium)
            Text('远程 Pi 读取该环境的 ~/.pi/agent/mcp.json，支持 HTTP 和 stdio。配置可由远程会话中的 Agent 完成；项目目录内的 MCP 配置不会自动执行。')
              .fontSize(ComponentMetrics.typeCaption).lineHeight(ComponentMetrics.lineCaption).fontColor($r('app.color.text_secondary'))
          }
          if (this.error) Text(this.error).fontSize(ComponentMetrics.typeCaption).fontColor($r('app.color.error_color'))
          if (this.confirmLeave) {
            Text('放弃尚未保存的修改？').fontSize(ComponentMetrics.typeBody).fontColor($r('app.color.text_primary'))
            Row({ space: ComponentMetrics.spaceSm }) {
              FormAction({ label: '继续编辑', onAction: () => { this.confirmLeave = false; if (this.externalLeave) this.onLeaveCancelled(); } })
              FormAction({ label: '放弃修改', destructive: true, onAction: () => this.finishLeave() })
            }
          }
        }.width('100%').constraintSize({ maxWidth: ComponentMetrics.formMaxWidth }).padding(ComponentMetrics.pageInset).alignItems(HorizontalAlign.Start)
      }.width('100%').layoutWeight(1).align(Alignment.TopStart)
    }.width('100%').height('100%').backgroundColor($r('app.color.app_background'))
  }
}
