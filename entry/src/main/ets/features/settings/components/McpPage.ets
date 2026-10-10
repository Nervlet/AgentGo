import { SavedSecretView } from './SavedSecretView';
import { SettingsRow } from './SettingsRow';
import { SettingsSaveBar } from './SettingsSaveBar';
import { ApplicationIntegrations } from '../../../core/application/ApplicationIntegrations';
import { DeviceMcpRuntime } from '../../../core/mcp/DeviceMcpRuntime';
import { DeviceMcpServer } from '../../../core/mcp/DeviceMcpModels';
import { HostProfile } from '../../../core/ssh/HostProfile';
import { ComponentMetrics } from '../../../shared/model/ComponentMetrics';
import { FormField } from '../../../shared/components/FormField';
import { FormAction } from '../../../shared/components/FormAction';
import { WorkbenchIcon } from '../../../shared/components/WorkbenchIcon';
import { EditorStatus } from '../../../shared/model/EditorStatus';
import { SettingsHeader } from './SettingsHeader';
import { SettingsDevicePicker } from './SettingsDevicePicker';
import { SettingsDrafts } from '../../../core/storage/SettingsDrafts';

interface McpDraftLocation { targetId: string; targetKey: string; }
interface McpDraftCursor { serverId: string; editing: boolean; }

class McpEditorDraft {
  serverId: string = ''; name: string = ''; url: string = ''; token: string = ''; transport: string = 'http';
  command: string = ''; argumentsJson: string = '[]'; environmentJson: string = ''; clearEnvironment: boolean = false;
  hasEnvironment: boolean = false; enabled: boolean = true; clearToken: boolean = false; hasToken: boolean = false;
  revision: string = ''; saved: string = ''; dirty: boolean = false; editing: boolean = false; error: string = ''; editable: boolean = true;
}

@Component
export struct McpPage {
  @Prop viewportWidth: number = 400;
  @StorageProp('appAccentColor') private accent: string = '#355ADB';
  @Prop @Watch('hostsChanged') hosts: HostProfile[] = [];
  @State private targetId: string = 'local';
  @State private targetValid: boolean = true;
  @State private loading: boolean = false;
  @State private loadingMessage: string = '正在读取设备配置…';
  @State private transport: string = 'http';
  @State private command: string = '';
  @State private argumentsJson: string = '[]';
  @State private environmentJson: string = '';
  @State private clearEnvironment: boolean = false;
  @State private hasEnvironment: boolean = false;
  @State private editable: boolean = true;
  private targetKey: string = 'local';
  private listRequest: number = 0;
  private pageScroller: Scroller = new Scroller();
  @Prop rootBackVisible: boolean = true;
  @Prop @Watch('requestLeave') leaveRequest: number = 0;
  onClose: () => void = (): void => {};
  onEditorState: (status: EditorStatus) => void = (_status: EditorStatus): void => {};
  onLeaveAllowed: () => void = (): void => {};
  onLeaveCancelled: () => void = (): void => {};
  @State private servers: DeviceMcpServer[] = [];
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
  @State private confirmDelete: boolean = false;
  private revision: string = '';
  private saved: string = '';
  private stop?: () => void;
  private active: boolean = true;
  aboutToAppear(): void {
    this.active = true;
    const location = SettingsDrafts.read<McpDraftLocation>('mcp/location');
    if (location) { this.targetId = location.targetId; this.targetKey = location.targetKey; this.hostsChanged(); }
    this.restoreTarget(); this.report(); this.reload();
    this.stop = DeviceMcpRuntime.subscribe((target: string, progress?: string): void => {
      if (target !== this.targetId) return;
      if (progress) this.loadingMessage = progress; else if (!this.busy) this.reload();
    });
  }
  aboutToDisappear(): void {
    this.keepDraft(); SettingsDrafts.flush();
    this.active = false; this.listRequest++; this.stop?.(); this.token = ''; this.environmentJson = '';
    this.onEditorState({ dirty: false, busy: false });
  }
  private options(): SelectOption[] {
    const options: SelectOption[] = [{ value: '本机' }];
    this.hosts.filter(host => !host.removed).forEach(host => options.push({ value: host.name + ' · SSH' }));
    if (this.targetId !== 'local' && !this.hosts.some(host => host.id === this.targetId && !host.removed)) options.push({ value: '已移除的设备' });
    return options;
  }
  private targetIndex(): number {
    if (this.targetId === 'local') return 0;
    const index = this.hosts.filter(host => !host.removed).findIndex(host => host.id === this.targetId);
    return index >= 0 ? index + 1 : this.options().length - 1;
  }
  private targetLabel(): string { return this.options()[this.targetIndex()]?.value as string ?? '选择设备'; }
  private hostsChanged(): void {
    try { this.targetValid = this.targetKey === DeviceMcpRuntime.targetKey(this.targetId); } catch (_) { this.targetValid = false; }
    if (!this.targetValid) {
      this.listRequest++; this.loading = false; this.servers = [];
      this.error = '设备连接已变更或移除，草稿已保留。请重新选择设备。';
    }
  }
  private draftKey(): string { return 'mcp/draft/' + JSON.stringify([this.targetKey, this.serverId]); }
  private restoreTarget(): void {
    const cursor = SettingsDrafts.read<McpDraftCursor>('mcp/cursor/' + this.targetKey);
    this.serverId = cursor?.serverId ?? '';
    this.applyDraft(cursor?.editing ? SettingsDrafts.read<McpEditorDraft>(this.draftKey()) ?? new McpEditorDraft() : new McpEditorDraft());
  }
  private keepDraft(): void {
    if (!this.active || this.busy) return;
    SettingsDrafts.put('mcp/location', JSON.stringify({ targetId: this.targetId, targetKey: this.targetKey } as McpDraftLocation));
    SettingsDrafts.put('mcp/cursor/' + this.targetKey, JSON.stringify({ serverId: this.serverId, editing: this.editing } as McpDraftCursor));
    if (!this.editing) return;
    if (!this.dirty()) { SettingsDrafts.remove(this.draftKey()); return; }
    const draft = new McpEditorDraft();
    draft.serverId = this.serverId; draft.name = this.name; draft.url = this.url; draft.token = this.token;
    draft.transport = this.transport; draft.command = this.command; draft.argumentsJson = this.argumentsJson;
    draft.environmentJson = this.environmentJson; draft.clearEnvironment = this.clearEnvironment; draft.hasEnvironment = this.hasEnvironment;
    draft.enabled = this.serverEnabled; draft.clearToken = this.clearToken; draft.hasToken = this.hasToken;
    draft.revision = this.revision; draft.saved = this.saved; draft.dirty = this.dirty(); draft.editing = this.editing;
    draft.error = this.error; draft.editable = this.editable; SettingsDrafts.put(this.draftKey(), JSON.stringify(draft));
  }
  private applyDraft(draft: McpEditorDraft): void {
    this.serverId = draft.serverId; this.name = draft.name; this.url = draft.url; this.token = draft.token;
    this.transport = draft.transport; this.command = draft.command; this.argumentsJson = draft.argumentsJson;
    this.environmentJson = draft.environmentJson; this.clearEnvironment = draft.clearEnvironment; this.hasEnvironment = draft.hasEnvironment;
    this.serverEnabled = draft.enabled; this.clearToken = draft.clearToken; this.hasToken = draft.hasToken;
    this.revision = draft.revision; this.saved = draft.saved; this.editing = draft.editing; this.error = draft.error; this.editable = draft.editable;
  }
  private async selectTarget(index: number): Promise<void> {
    if (this.busy || this.confirmDelete) return;
    const id = index === 0 ? 'local' : this.hosts.filter(host => !host.removed)[index - 1]?.id;
    if (!id) return;
    const key = DeviceMcpRuntime.targetKey(id); if (key === this.targetKey && this.targetValid) return;
    this.keepDraft(); this.listRequest++; this.targetId = id; this.targetKey = key; this.targetValid = true;
    this.restoreTarget();
    this.servers = []; this.report(); this.pageScroller.scrollTo({ xOffset: 0, yOffset: 0, animation: false }); await this.reload();
  }
  private async reload(): Promise<void> {
    const request = ++this.listRequest, target = this.targetId, key = this.targetKey; this.loading = true; this.loadingMessage = '正在读取设备配置…';
    try {
      const servers = await DeviceMcpRuntime.list(target);
      if (this.active && request === this.listRequest && key === this.targetKey) { this.servers = servers; if (!this.editing) this.error = ''; }
    } catch (error) { if (this.active && request === this.listRequest) this.error = (error as Error).message; }
    finally { if (this.active && request === this.listRequest) this.loading = false; }
  }
  private snapshot(): string { return JSON.stringify([this.name, this.url, this.transport, this.command, this.argumentsJson, this.serverEnabled, this.clearToken, this.clearEnvironment]); }
  private dirty(): boolean { return this.editing && (!!this.token || !!this.environmentJson || this.snapshot() !== this.saved); }
  private report(): void {
    this.keepDraft(); this.onEditorState({ dirty: this.dirty(), busy: this.busy });
  }
  private open(server?: DeviceMcpServer): void {
    if (!this.targetValid || this.busy) return;
    this.keepDraft(); this.serverId = server?.id ?? '';
    const draft = SettingsDrafts.read<McpEditorDraft>(this.draftKey());
    if (draft) { this.applyDraft(draft); this.report(); return; }
    this.transport = server?.transport ?? 'http'; this.command = server?.command ?? ''; this.argumentsJson = server?.argumentsJson ?? '[]';
    this.environmentJson = ''; this.clearEnvironment = false; this.hasEnvironment = server?.hasEnvironment ?? false; this.editable = server?.editable ?? true;
    this.serverId = server?.id ?? ''; this.name = server?.name ?? ''; this.url = server?.url ?? '';
    this.serverEnabled = server?.enabled ?? true; this.revision = server?.revision ?? ''; this.hasToken = server?.hasToken ?? false;
    this.clearToken = false; this.token = ''; this.error = ''; this.confirmDelete = false; this.editing = true; this.saved = this.snapshot(); this.report();
  }
  private requestLeave(): void { this.leave(true); }
  private leave(external: boolean = false): void {
    if (this.busy) { if (external) this.onLeaveCancelled(); return; }
    this.keepDraft(); SettingsDrafts.flush();
    if (external) this.onLeaveAllowed();
    else if (this.editing) { this.editing = false; this.error = ''; this.report(); }
    else this.onClose();
  }
  private discardDraft(): void {
    SettingsDrafts.remove(this.draftKey()); this.editing = false;
    this.open(this.servers.find(server => server.id === this.serverId));
  }
  private async readSavedSecret(environment: boolean = false): Promise<string> {
    const value = await DeviceMcpRuntime.savedSecrets(this.targetId, this.serverId, this.revision);
    try { return environment ? value.environmentJson : value.token; }
    finally { value.token = ''; value.environmentJson = ''; }
  }
  private async save(): Promise<void> {
    if (this.busy || !this.targetValid || !this.editable) return;
    this.busy = true; this.error = ''; this.report();
    try {
      await ApplicationIntegrations.saveMcp(this.targetId, { transport: this.transport, command: this.command || undefined,
        argumentsJson: this.argumentsJson, environmentJson: this.environmentJson || undefined, clearEnvironment: this.clearEnvironment, id: this.serverId || undefined, name: this.name, url: this.url, enabled: this.serverEnabled,
        token: this.token || undefined, clearToken: this.clearToken, revision: this.revision || undefined });
      this.token = ''; this.environmentJson = ''; this.editing = false; SettingsDrafts.remove(this.draftKey()); await SettingsDrafts.flush(); await this.reload();
    } catch (error) { this.error = (error as Error).message; }
    finally { this.busy = false; this.report(); }
  }
  private async remove(): Promise<void> {
    if (this.busy || !this.targetValid) return;
    this.busy = true; this.report();
    try { await ApplicationIntegrations.removeMcp(this.targetId, this.serverId, this.revision); SettingsDrafts.remove(this.draftKey()); this.editing = false; this.environmentJson = ''; this.token = ''; await SettingsDrafts.flush(); await this.reload(); }
    catch (error) { this.error = (error as Error).message; }
    finally { this.busy = false; this.confirmDelete = false; this.report(); }
  }
  @Builder private targetPicker() {
    SettingsDevicePicker({ pickerId: 'mcp-target', options: this.options(), selectedIndex: this.targetIndex(),
      value: this.targetLabel(), viewportWidth: this.viewportWidth, available: !this.busy && !this.confirmDelete,
      onSelect: (index: number): void => { this.selectTarget(index); } })
  }
  @Builder private addAction() {
    Row() {
      Button({ type: ButtonType.Normal }) {
        Row({ space: ComponentMetrics.spaceXs }) {
          WorkbenchIcon({ name: 'plus', iconSize: ComponentMetrics.iconInline, color: this.accent })
          Text('添加服务').fontSize(ComponentMetrics.typeBody).fontWeight(FontWeight.Medium).fontColor(this.accent)
        }
      }.id('mcp-add').height(ComponentMetrics.touchSize).padding({ left: ComponentMetrics.spaceMd, right: ComponentMetrics.spaceMd })
        .borderRadius(ComponentMetrics.controlRadius).backgroundColor(Color.Transparent)
        .enabled(!this.busy && this.targetValid).accessibilityText('添加 MCP 服务').onClick(() => this.open())
    }.width('100%').justifyContent(FlexAlign.End)
  }
  build() {
    Column() {
      SettingsHeader({ title: this.editing ? this.serverId ? '编辑 MCP 服务' : '添加 MCP 服务' : 'MCP 服务',
        backVisible: this.editing || this.rootBackVisible, backLabel: this.editing ? 'MCP 服务' : '设置',
        actionEnabled: !this.busy, onBack: () => this.leave(), accessory: () => { this.targetPicker(); } })

      Scroll(this.pageScroller) {
        Column({ space: ComponentMetrics.spaceLg }) {
          if (this.editing) {
            FormField({ horizontal: this.viewportWidth >= ComponentMetrics.settingsInlineWidth, fieldId: 'mcp-name', label: '名称', value: this.name, editable: !this.busy, limit: 60,
              helper: this.targetId === 'local' ? '' : '字母、数字、下划线或短横线。', onChange: (value: string) => { this.name = value; this.report(); } })
            if (this.targetId !== 'local') {
              Column({ space: ComponentMetrics.spaceSm }) {
                Text('连接方式').fontSize(ComponentMetrics.typeCaption).fontColor($r('app.color.text_secondary'))
                Select([{ value: 'HTTP' }, { value: 'stdio · 启动命令' }]).id('mcp-transport').selected(this.transport === 'http' ? 0 : 1)
                  .value(this.transport === 'http' ? 'HTTP' : 'stdio · 启动命令').width('100%').height(ComponentMetrics.touchSize)
                  .font({ size: ComponentMetrics.typeBody }).fontColor($r('app.color.text_primary')).backgroundColor($r('app.color.component_inset'))
                  .enabled(!this.busy && !this.serverId).accessibilityText('MCP 连接方式').onSelect((index: number): void => { this.transport = index === 0 ? 'http' : 'stdio'; this.report(); })
              }.width('100%').alignItems(HorizontalAlign.Start)
            }
            if (this.transport === 'http') {
            FormField({ horizontal: this.viewportWidth >= ComponentMetrics.settingsInlineWidth, fieldId: 'mcp-url', label: '服务地址', value: this.url, placeholder: 'https://example.com/mcp', editable: !this.busy,
              helper: 'Streamable HTTP 地址；令牌单独填写。', onChange: (value: string) => { this.url = value; this.report(); } })
            FormField({ horizontal: this.viewportWidth >= ComponentMetrics.settingsInlineWidth, fieldId: 'mcp-token', identity: this.serverId, label: '访问令牌（可选）', value: this.token, secret: true, limit: 16000, editable: !this.busy,
              helper: this.hasToken ? '已保存；留空保留当前令牌。' : '公开服务可留空。需要 OAuth 的服务暂请使用其访问令牌。',
              onChange: (value: string) => { this.token = value; this.report(); } })
            if (this.hasToken) {
              SavedSecretView({ viewId: 'mcp-saved-token', label: '访问令牌', identity: JSON.stringify([this.targetKey, this.serverId, this.revision, this.servers.find((server: DeviceMcpServer): boolean => server.id === this.serverId)?.revision]),
                available: !this.busy && this.targetValid && this.servers.some((server: DeviceMcpServer): boolean => server.id === this.serverId && server.revision === this.revision), load: (): Promise<string> => this.readSavedSecret() })
              Row() {
                Text('清除已保存的令牌').layoutWeight(1).fontSize(ComponentMetrics.typeBody).fontColor($r('app.color.text_secondary'))
                Toggle({ type: ToggleType.Switch, isOn: this.clearToken }).enabled(!this.busy).onChange((value: boolean) => { this.clearToken = value; this.report(); })
              }.constraintSize({ minHeight: ComponentMetrics.touchSize })
            }
            } else {
              FormField({ horizontal: this.viewportWidth >= ComponentMetrics.settingsInlineWidth, fieldId: 'mcp-command', label: '启动命令', value: this.command, placeholder: 'npx', editable: !this.busy,
                helper: '在所选 SSH 设备上运行。', onChange: (value: string): void => { this.command = value; this.report(); } })
              FormField({ horizontal: this.viewportWidth >= ComponentMetrics.settingsInlineWidth, fieldId: 'mcp-args', label: '参数', value: this.argumentsJson, placeholder: '["-y", "your-mcp-package"]', editable: !this.busy, limit: 32000,
                helper: 'JSON 字符串数组。', onChange: (value: string): void => { this.argumentsJson = value; this.report(); } })
              FormField({ horizontal: this.viewportWidth >= ComponentMetrics.settingsInlineWidth, fieldId: 'mcp-env', label: '环境变量', value: this.environmentJson, secret: true, editable: !this.busy, limit: 32000,
                helper: this.hasEnvironment ? '已保存；留空保留。填写 JSON 对象可替换。' : '可选的 JSON 对象，如 {"API_KEY":"…"}。', onChange: (value: string): void => { this.environmentJson = value; this.report(); } })
              if (this.hasEnvironment) SavedSecretView({ viewId: 'mcp-saved-environment', label: '环境变量',
                identity: JSON.stringify([this.targetKey, this.serverId, this.revision, this.servers.find((server: DeviceMcpServer): boolean => server.id === this.serverId)?.revision]),
                available: !this.busy && this.targetValid && this.servers.some((server: DeviceMcpServer): boolean => server.id === this.serverId && server.revision === this.revision),
                load: (): Promise<string> => this.readSavedSecret(true) })
              if (this.hasEnvironment) Row() {
                Text('清除已保存的环境变量').layoutWeight(1).fontSize(ComponentMetrics.typeBody).fontColor($r('app.color.text_secondary'))
                Toggle({ type: ToggleType.Switch, isOn: this.clearEnvironment }).enabled(!this.busy).accessibilityText('清除已保存的环境变量')
                  .onChange((value: boolean): void => { this.clearEnvironment = value; this.report(); })
              }.constraintSize({ minHeight: ComponentMetrics.touchSize })
            }
            Row() {
              Text('启用').layoutWeight(1).fontSize(ComponentMetrics.typeLabel).fontColor($r('app.color.text_primary'))
              Toggle({ type: ToggleType.Switch, isOn: this.serverEnabled }).enabled(!this.busy).onChange((value: boolean) => { this.serverEnabled = value; this.report(); })
            }.constraintSize({ minHeight: ComponentMetrics.touchSize })
            Text('仅在所选设备生效，从下一轮任务开始使用。').fontSize(ComponentMetrics.typeCaption).fontColor($r('app.color.text_secondary'))
            SettingsSaveBar({ actionId: 'mcp-save', label: '保存', status: this.dirty() ? '草稿自动保留，保存后生效' : '', actionEnabled: this.targetValid && this.editable && this.dirty(), busy: this.busy, onSave: () => { this.save(); } })
            if (this.dirty()) FormAction({ actionId: 'mcp-discard-draft', label: '放弃草稿', quiet: true, available: !this.busy, onAction: () => this.discardDraft() })
            if (this.serverId) FormAction({ label: '删除服务', quiet: true, destructive: true, available: !this.busy, onAction: () => { this.confirmDelete = true; } })
            if (this.confirmDelete) {
              Text('移除此设备上的 MCP 配置，MCP 服务本身与数据保留。').fontSize(ComponentMetrics.typeBody).fontColor($r('app.color.text_primary'))
              Row({ space: ComponentMetrics.spaceSm }) {
                FormAction({ label: '取消', onAction: () => { this.confirmDelete = false; } })
                FormAction({ label: '确认删除', destructive: true, busy: this.busy, onAction: () => { this.remove(); } })
              }
            }
          } else {
            this.addAction()
            if (this.loading) {
              Row({ space: ComponentMetrics.spaceSm }) {
                LoadingProgress().width(20).height(20)
                Text(this.loadingMessage).fontSize(ComponentMetrics.typeCaption).fontColor($r('app.color.text_secondary'))
              }.width('100%')
            } else if (this.servers.length === 0 && !this.error) {
              Column({ space: ComponentMetrics.spaceSm }) {
                WorkbenchIcon({ name: 'settings', iconSize: ComponentMetrics.spaceXl, color: $r('app.color.text_muted') })
                Text('连接你的工具').fontSize(ComponentMetrics.typeHeading).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary'))
                Text('为这台设备添加 MCP 服务。').fontSize(ComponentMetrics.typeCaption)
                  .lineHeight(ComponentMetrics.lineCaption).fontColor($r('app.color.text_secondary'))
              }.width('100%').padding({ top: ComponentMetrics.spaceXl, bottom: ComponentMetrics.spaceSection }).alignItems(HorizontalAlign.Start)
            } else {
              Column() {
                ForEach(this.servers, (server: DeviceMcpServer) => {
                  SettingsRow({ rowId: 'mcp-server-' + server.id, icon: 'server', title: server.name,
                    description: server.transport === 'http' ? 'HTTP' : 'stdio', status: server.enabled ? '已启用' : '已关闭', onOpen: () => this.open(server) })
                }, (server: DeviceMcpServer) => server.id)
              }.width('100%').border({ width: { top: 0.5 }, color: $r('app.color.settings_divider') })
            }

          }
          if (this.editing && !this.editable) Text('此服务使用了当前表单无法编辑的配置，请在远程文件中修改。').fontSize(ComponentMetrics.typeCaption).fontColor($r('app.color.text_secondary'))
          if (this.error) {
            Text(this.error).id('mcp-error').fontSize(ComponentMetrics.typeCaption).lineHeight(ComponentMetrics.lineCaption).fontColor($r('app.color.error_color')).width('100%')
            if (!this.editing) FormAction({ label: '重新读取', quiet: true, available: !this.loading && this.targetValid, onAction: (): void => { this.reload(); } })
          }

        }.width('100%').padding({ left: ComponentMetrics.pageInset, right: ComponentMetrics.pageInset, bottom: ComponentMetrics.spaceXl }).alignItems(HorizontalAlign.Start)
      }.width('100%').layoutWeight(1).align(Alignment.TopStart)
    }.id('mcp-page').width('100%').height('100%').backgroundColor($r('app.color.settings_background'))
  }
}
