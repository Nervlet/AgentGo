import { localized } from '../../../shared/i18n/Localization';
import { SavedSecretView } from './SavedSecretView';
import { SettingsSaveBar } from './SettingsSaveBar';
import { ApplicationIntegrations } from '../../../core/application/ApplicationIntegrations';
import { DeviceMcpRuntime } from '../../../core/mcp/DeviceMcpRuntime';
import { DeviceMcpServer } from '../../../core/mcp/DeviceMcpModels';
import { HostProfile } from '../../../core/ssh/HostProfile';
import { ComponentMetrics } from '../../../shared/model/ComponentMetrics';
import { settingsContentMaxWidth } from '../model/SettingsLayout';
import { FormField } from '../../../shared/components/FormField';
import { FormAction } from '../../../shared/components/FormAction';
import { WorkbenchIcon } from '../../../shared/components/WorkbenchIcon';
import { EditorStatus } from '../../../shared/model/EditorStatus';
import { PageHeader } from '../../../shared/components/PageHeader';
import { SettingsDevicePicker } from './SettingsDevicePicker';
import { SettingsDrafts } from '../../../core/storage/SettingsDrafts';
import { reportSettingsResult, settingsSaved, settingsNotSaved, withReadTimeout } from '../model/SettingsBackgroundWork';
import { CredentialRuntime } from '../../../core/credentials/CredentialRuntime';

interface McpDraftLocation { targetId: string; targetKey: string; }

/** Command arguments are edited one per line and stored as a JSON string array. */
function argumentLines(json: string): string {
  try {
    const value = JSON.parse(json) as string[];
    if (Array.isArray(value) && value.every((item: string): boolean => typeof item === 'string')) return value.join('\n');
  } catch (_) { /* Keep text the form cannot interpret. */ }
  return json;
}
function argumentsJson(lines: string): string {
  return JSON.stringify(lines.split('\n').map((line: string): string => line.trim()).filter((line: string): boolean => line.length > 0));
}
/** Environment variables are edited as NAME=value lines and stored as a JSON object. */
function environmentJson(lines: string): string {
  const entries: Record<string, string> = {};
  let count = 0;
  const rows = lines.split('\n');
  for (let index = 0; index < rows.length; index++) {
    const line = rows[index].trim();
    if (!line) continue;
    const separator = line.indexOf('=');
    if (separator <= 0) throw new Error(localized($r('app.string.settings_mcp_environment_line_invalid'), index + 1));
    entries[line.slice(0, separator).trim()] = line.slice(separator + 1);
    count++;
  }
  return count > 0 ? JSON.stringify(entries) : '';
}
interface McpDraftCursor { serverId: string; editing: boolean; }

class McpEditorDraft {
  serverId: string = ''; name: string = ''; url: string = ''; token: string = ''; transport: string = 'http';
  command: string = ''; argumentsJson: string = ''; environmentJson: string = ''; clearEnvironment: boolean = false;
  hasEnvironment: boolean = false; enabled: boolean = true; clearToken: boolean = false; hasToken: boolean = false;
  revision: string = ''; saved: string = ''; dirty: boolean = false; editing: boolean = false; error: string = ''; editable: boolean = true;
}

@Component
export struct McpPage {
  @StorageProp('appLanguageRevision') private appLanguageRevision: number = 0;
  private localized(resource: Resource, ...args: Array<string | number>): string {
    this.appLanguageRevision;
    return localized(resource, ...args);
  }

  @Prop viewportWidth: number = 400;
  @Prop @Watch('hostsChanged') hosts: HostProfile[] = [];
  @State private targetId: string = 'local';
  @State private targetValid: boolean = true;
  @State private loading: boolean = false;
  @State private loadingMessage: string = this.localized($r('app.string.settings_reading_device_configuration_518'));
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
  /** The service whose switch is saving; its row shows the new value until the list reloads. */
  @State private pendingServer: string = '';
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
  private options(): string[] {
    const options: string[] = [this.localized($r('app.string.settings_this_device_187'))];
    this.hosts.filter(host => !host.removed).forEach(host => options.push(host.name));
    if (this.targetId !== 'local' && !this.hosts.some(host => host.id === this.targetId && !host.removed)) options.push(this.localized($r('app.string.settings_removed_device_519')));
    return options;
  }
  private targetIndex(): number {
    if (this.targetId === 'local') return 0;
    const index = this.hosts.filter(host => !host.removed).findIndex(host => host.id === this.targetId);
    return index >= 0 ? index + 1 : this.options().length - 1;
  }
  // The list action lives in the header; an unavailable target hides it so Back stays enabled.
  private addVisible(): boolean { return !this.editing && this.targetValid && (this.loading || this.servers.length > 0 || !!this.error); }
  private hostsChanged(): void {
    try { this.targetValid = this.targetKey === DeviceMcpRuntime.targetKey(this.targetId); } catch (_) { this.targetValid = false; }
    if (!this.targetValid) {
      this.listRequest++; this.loading = false; this.servers = [];
      this.error = this.localized($r('app.string.settings_device_connection_changed_or_was_removed_your_draft_is_preserved__520'));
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
    const request = ++this.listRequest, target = this.targetId, key = this.targetKey; this.loading = true; this.loadingMessage = this.localized($r('app.string.settings_reading_device_configuration_518'));
    try {
      const servers = await withReadTimeout(DeviceMcpRuntime.list(target));
      if (this.active && request === this.listRequest && key === this.targetKey) { this.servers = servers; if (!this.editing) this.error = ''; }
    } catch (error) { if (this.active && request === this.listRequest) this.error = (error as Error).message; }
    finally { if (this.active && request === this.listRequest) this.loading = false; }
  }
  private snapshot(): string { return JSON.stringify([this.name, this.url, this.transport, this.command, this.argumentsJson, this.serverEnabled, this.clearToken, this.clearEnvironment]); }
  private dirty(): boolean { return this.editing && (!!this.token || !!this.environmentJson || this.snapshot() !== this.saved); }
  private report(): void {
    if (!this.active) return;
    this.keepDraft(); this.onEditorState({ dirty: this.dirty(), busy: false });
  }
  private open(server?: DeviceMcpServer): void {
    if (!this.targetValid || this.busy) return;
    this.keepDraft(); this.serverId = server?.id ?? '';
    const draft = SettingsDrafts.read<McpEditorDraft>(this.draftKey());
    if (draft) { this.applyDraft(draft); this.report(); return; }
    this.transport = server?.transport ?? 'http'; this.command = server?.command ?? ''; this.argumentsJson = argumentLines(server?.argumentsJson ?? '[]');
    this.environmentJson = ''; this.clearEnvironment = false; this.hasEnvironment = server?.hasEnvironment ?? false; this.editable = server?.editable ?? true;
    this.serverId = server?.id ?? ''; this.name = server?.name ?? ''; this.url = server?.url ?? '';
    this.serverEnabled = server?.enabled ?? true; this.revision = server?.revision ?? ''; this.hasToken = server?.hasToken ?? false;
    this.clearToken = false; this.token = ''; this.error = ''; this.confirmDelete = false; this.editing = true; this.saved = this.snapshot(); this.report();
  }
  private requestLeave(): void { this.leave(true); }
  /** Leaving the page never waits for a save; only closing the editor that is being saved does. */
  private leave(external: boolean = false): void {
    if (this.busy && !external && this.editing) return;
    this.keepDraft(); SettingsDrafts.flush();
    if (external) this.onLeaveAllowed();
    else if (this.editing) { this.editing = false; this.error = ''; this.report(); }
    else this.onClose();
  }
  private discardDraft(): void {
    SettingsDrafts.remove(this.draftKey()); this.editing = false;
    this.open(this.servers.find(server => server.id === this.serverId));
  }
  private async readSavedSecret(): Promise<string> {
    const value = await DeviceMcpRuntime.savedSecrets(this.targetId, this.serverId, this.revision);
    try { return value.token; }
    finally { value.token = ''; value.environmentJson = ''; }
  }
  private async save(): Promise<void> {
    if (this.busy || !this.targetValid || !this.editable) return;
    let environment = '';
    try { environment = environmentJson(this.environmentJson); } catch (error) { this.error = (error as Error).message; return; }
    this.busy = true; this.error = ''; this.report();
    try {
      await ApplicationIntegrations.saveMcp(this.targetId, { transport: this.transport, command: this.command || undefined,
        argumentsJson: argumentsJson(this.argumentsJson), environmentJson: environment || undefined, clearEnvironment: this.clearEnvironment, id: this.serverId || undefined, name: this.name, url: this.url, enabled: this.serverEnabled,
        token: this.token || undefined, clearToken: this.clearToken, revision: this.revision || undefined });
      if (!this.active) { SettingsDrafts.remove(this.draftKey()); await SettingsDrafts.flush(); reportSettingsResult(settingsSaved(this.name)); return; }
      this.token = ''; this.environmentJson = ''; this.editing = false; SettingsDrafts.remove(this.draftKey()); await SettingsDrafts.flush(); await this.reload();
    } catch (error) {
      if (this.active) this.error = (error as Error).message;
      else reportSettingsResult(settingsNotSaved(this.name, (error as Error).message));
    }
    finally { this.busy = false; this.report(); }
  }
  private async remove(): Promise<void> {
    if (this.busy || !this.targetValid) return;
    this.busy = true; this.report();
    try { await ApplicationIntegrations.removeMcp(this.targetId, this.serverId, this.revision); SettingsDrafts.remove(this.draftKey()); this.editing = false; this.environmentJson = ''; this.token = ''; await SettingsDrafts.flush(); await this.reload(); }
    catch (error) {
      if (this.active) this.error = (error as Error).message;
      else reportSettingsResult(settingsNotSaved(this.name, (error as Error).message));
    }
    finally { this.busy = false; this.confirmDelete = false; this.report(); }
  }
  /** Changes one saved field of a listed service without opening its editor; the rest of its configuration is kept. */
  private async saveServer(server: DeviceMcpServer, enabled: boolean, clearToken: boolean, clearEnvironment: boolean): Promise<void> {
    await ApplicationIntegrations.saveMcp(this.targetId, { transport: server.transport, command: server.command || undefined,
      argumentsJson: server.argumentsJson, clearEnvironment, id: server.id, name: server.name, url: server.url, enabled,
      clearToken, revision: server.revision });
  }
  private async toggleServer(server: DeviceMcpServer, enabled: boolean): Promise<void> {
    if (this.busy || this.pendingServer || !this.targetValid || !server.editable || server.enabled === enabled) return;
    this.pendingServer = server.id; this.error = '';
    try {
      await this.saveServer(server, enabled, false, false);
      if (!this.active) reportSettingsResult(settingsSaved(server.name)); else await this.reload();
    } catch (error) {
      if (this.active) this.error = (error as Error).message;
      else reportSettingsResult(settingsNotSaved(server.name, (error as Error).message));
    } finally { this.pendingServer = ''; }
  }
  private serverEnabledShown(server: DeviceMcpServer): boolean {
    return this.pendingServer === server.id ? !server.enabled : server.enabled;
  }
  /** Erasing a saved secret cannot be undone, so it is confirmed and applied on its own. */
  private confirmClear(kind: string): void {
    const server = this.servers.find((item: DeviceMcpServer): boolean => item.id === this.serverId && item.revision === this.revision);
    if (!server || this.busy) return;
    this.getUIContext().showAlertDialog({
      title: kind === 'token' ? this.localized($r('app.string.settings_clear_saved_token_532')) : this.localized($r('app.string.settings_clear_saved_environment_variables_540')),
      message: this.localized($r('app.string.settings_mcp_clear_secret_message')),
      primaryButton: { value: this.localized($r('app.string.settings_mcp_clear_confirm')), action: (): void => { this.clearSecret(server, kind); } },
      secondaryButton: { value: this.localized($r('app.string.settings_cancel_180')), action: (): void => {} }
    });
  }
  private async clearSecret(server: DeviceMcpServer, kind: string): Promise<void> {
    if (this.busy) return;
    this.busy = true; this.error = ''; this.report();
    try {
      await this.saveServer(server, server.enabled, kind === 'token', kind === 'environment');
      if (!this.active) return;
      await this.reload();
      const next = this.servers.find((item: DeviceMcpServer): boolean => item.id === server.id);
      this.revision = next?.revision ?? this.revision; this.hasToken = next?.hasToken ?? false; this.hasEnvironment = next?.hasEnvironment ?? false;
      this.saved = this.snapshot();
    } catch (error) { if (this.active) this.error = (error as Error).message; }
    finally { this.busy = false; this.report(); }
  }
  @Builder private serverRow(server: DeviceMcpServer) {
    Row({ space: ComponentMetrics.spaceMd }) {
      Button({ type: ButtonType.Normal }) {
        Row({ space: ComponentMetrics.spaceLg }) {
          WorkbenchIcon({ name: 'server', iconSize: ComponentMetrics.iconAction, color: $r('app.color.text_secondary') })
          Column({ space: ComponentMetrics.spaceXs }) {
            Text(server.name).fontSize(ComponentMetrics.typeLabel).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary'))
              .width('100%').maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
            Text(server.transport === 'http' ? this.localized($r('app.string.settings_mcp_transport_http')) : this.localized($r('app.string.settings_stdio_launch_command_525')))
              .fontSize(ComponentMetrics.typeCaption).fontColor($r('app.color.text_secondary')).width('100%')
          }.layoutWeight(1).alignItems(HorizontalAlign.Start)
        }.width('100%').padding({ top: ComponentMetrics.spaceLg, bottom: ComponentMetrics.spaceLg })
      }.id('mcp-server-' + server.id).layoutWeight(1).padding(0).borderRadius(0).backgroundColor(Color.Transparent)
        .accessibilityText(server.name).enabled(!this.busy).onClick(() => this.open(server))
      Toggle({ type: ToggleType.Switch, isOn: this.serverEnabledShown(server) }).id('mcp-server-enabled-' + server.id)
        .width(ComponentMetrics.touchSize).height(28).responseRegion({ x: 0, y: -8, width: ComponentMetrics.touchSize, height: ComponentMetrics.touchSize })
        .enabled(!this.busy && !this.pendingServer && server.editable && this.targetValid)
        .accessibilityText(this.localized($r('app.string.settings_enable_feature_named'), server.name))
        .onChange((value: boolean): void => { this.toggleServer(server, value); })
    }.width('100%').constraintSize({ minHeight: ComponentMetrics.settingsRowHeight })
      .border({ width: { bottom: 0.5 }, color: $r('app.color.settings_divider') })
  }
  @Builder private targetPicker() {
    SettingsDevicePicker({ pickerId: 'mcp-target', options: this.options(), selectedIndex: this.targetIndex(),
      available: !this.busy && !this.confirmDelete, onSelect: (index: number): void => { this.selectTarget(index); } })
  }
  build() {
    Column() {
      PageHeader({ settingsStyle: true,
        title: this.editing ? this.serverId ? this.localized($r('app.string.settings_edit_mcp_service_522')) : this.localized($r('app.string.settings_add_mcp_service_521')) : this.localized($r('app.string.settings_mcp_services_55')),
        level: this.editing ? 3 : 2,
        backVisible: this.editing || this.rootBackVisible, backLabel: this.editing ? this.localized($r('app.string.settings_mcp_services_55')) : this.localized($r('app.string.settings_settings_184')),
        actionLabel: this.addVisible() ? this.localized($r('app.string.settings_add_185')) : '', actionId: 'mcp-add',
        actionEnabled: !this.busy, onBack: () => this.leave(), onAction: () => this.open() }).margin({ bottom: ComponentMetrics.spaceLg })
      this.targetPicker()

      Scroll(this.pageScroller) {
        Column({ space: ComponentMetrics.spaceLg }) {
          if (this.editing) {
            FormField({ horizontal: this.viewportWidth >= ComponentMetrics.settingsInlineWidth, fieldId: 'mcp-name', label: this.localized($r('app.string.settings_name_360')), value: this.name, editable: !this.busy, limit: 60,
              helper: this.targetId === 'local' ? '' : this.localized($r('app.string.settings_letters_numbers_underscores_or_hyphens_523')), onChange: (value: string) => { this.name = value; this.report(); } })
            if (this.targetId !== 'local') {
              Column({ space: ComponentMetrics.spaceSm }) {
                Text(this.localized($r('app.string.settings_connection_method_524'))).fontSize(ComponentMetrics.typeCaption).fontColor($r('app.color.text_secondary'))
                Select([{ value: this.localized($r('app.string.settings_mcp_transport_http')) }, { value: this.localized($r('app.string.settings_stdio_launch_command_525')) }]).id('mcp-transport').selected(this.transport === 'http' ? 0 : 1)
                  .value(this.transport === 'http' ? this.localized($r('app.string.settings_mcp_transport_http')) : this.localized($r('app.string.settings_stdio_launch_command_525'))).width('100%').constraintSize({ minHeight: ComponentMetrics.touchSize })
                  .font({ size: ComponentMetrics.typeBody }).fontColor($r('app.color.text_primary')).backgroundColor($r('app.color.component_inset'))
                  .enabled(!this.busy && !this.serverId).accessibilityText(this.localized($r('app.string.settings_mcp_connection_method_526'))).onSelect((index: number): void => { this.transport = index === 0 ? 'http' : 'stdio'; this.report(); })
              }.width('100%').alignItems(HorizontalAlign.Start)
            }
            if (this.transport === 'http') {
            FormField({ horizontal: this.viewportWidth >= ComponentMetrics.settingsInlineWidth, fieldId: 'mcp-url', label: this.localized($r('app.string.settings_service_url_164')), value: this.url, placeholder: 'https://example.com/mcp', editable: !this.busy && this.editable,
              onChange: (value: string) => { this.url = value; this.report(); } })
            FormField({ horizontal: this.viewportWidth >= ComponentMetrics.settingsInlineWidth, fieldId: 'mcp-token', identity: this.serverId, label: this.localized($r('app.string.settings_access_token_optional_528')), value: this.token, secret: true, limit: 16000, editable: !this.busy && this.editable,
              helper: this.hasToken ? this.localized($r('app.string.settings_saved_leave_blank_to_keep_the_current_token_529')) : this.localized($r('app.string.settings_leave_blank_for_public_services_for_services_requiring_oauth_use__530')),
              onChange: (value: string) => { this.token = value; this.report(); } })
            if (this.hasToken) {
              SavedSecretView({ viewId: 'mcp-saved-token', label: this.localized($r('app.string.settings_access_token_531')), identity: JSON.stringify([this.targetKey, this.serverId, this.revision, this.servers.find((server: DeviceMcpServer): boolean => server.id === this.serverId)?.revision]),
                available: !this.busy && this.targetValid && this.servers.some((server: DeviceMcpServer): boolean => server.id === this.serverId && server.revision === this.revision), load: (): Promise<string> => this.readSavedSecret() })
              FormAction({ actionId: 'mcp-clear-token', label: this.localized($r('app.string.settings_clear_saved_token_532')), quiet: true, destructive: true,
                available: !this.busy && this.editable && !this.dirty(), onAction: (): void => this.confirmClear('token') })
            }
            } else {
              FormField({ horizontal: this.viewportWidth >= ComponentMetrics.settingsInlineWidth, fieldId: 'mcp-command', label: this.localized($r('app.string.settings_launch_command_533')), value: this.command, placeholder: 'npx', editable: !this.busy && this.editable,
                helper: this.localized($r('app.string.settings_runs_on_the_selected_ssh_device_534')), onChange: (value: string): void => { this.command = value; this.report(); } })
              FormField({ horizontal: this.viewportWidth >= ComponentMetrics.settingsInlineWidth, fieldId: 'mcp-args', label: this.localized($r('app.string.settings_arguments_535')), value: this.argumentsJson, placeholder: '-y\nyour-mcp-package', editable: !this.busy && this.editable, limit: 32000, multiline: true,
                helper: this.localized($r('app.string.settings_json_array_of_strings_536')), onChange: (value: string): void => { this.argumentsJson = value; this.report(); } })
              FormField({ horizontal: this.viewportWidth >= ComponentMetrics.settingsInlineWidth, fieldId: 'mcp-env', label: this.localized($r('app.string.settings_environment_variables_537')), value: this.environmentJson, editable: !this.busy && this.editable, limit: 32000, multiline: true,
                helper: this.hasEnvironment ? this.localized($r('app.string.settings_saved_leave_blank_to_keep_them_or_enter_a_json_object_to_replace__538')) : this.localized($r('app.string.settings_optional_json_object_such_as_api_key_539')), onChange: (value: string): void => { this.environmentJson = value; this.report(); } })
              if (this.hasEnvironment) SavedSecretView({ viewId: 'mcp-saved-environment', label: this.localized($r('app.string.settings_environment_variables_537')),
                identity: JSON.stringify([this.targetKey, this.serverId, this.revision, this.servers.find((server: DeviceMcpServer): boolean => server.id === this.serverId)?.revision]),
                available: !this.busy && this.targetValid && this.servers.some((server: DeviceMcpServer): boolean => server.id === this.serverId && server.revision === this.revision),
                load: async (): Promise<string> => { await CredentialRuntime.vault().unlock(); return DeviceMcpRuntime.savedEnvironment(this.targetId, this.serverId, this.revision); } })
              if (this.hasEnvironment) FormAction({ actionId: 'mcp-clear-environment', label: this.localized($r('app.string.settings_clear_saved_environment_variables_540')),
                quiet: true, destructive: true, available: !this.busy && this.editable && !this.dirty(), onAction: (): void => this.confirmClear('environment') })
            }
            Text(this.localized($r('app.string.settings_applies_only_to_the_selected_device_starting_with_the_next_task_t_542'))).fontSize(ComponentMetrics.typeCaption).fontColor($r('app.color.text_secondary'))
            SettingsSaveBar({ actionId: 'mcp-save', label: this.localized($r('app.string.settings_save_170')), status: '', actionEnabled: this.targetValid && this.editable && this.dirty(), busy: this.busy, onSave: () => { this.save(); } })
            if (this.dirty()) FormAction({ actionId: 'mcp-discard-draft', label: this.localized($r('app.string.settings_discard_draft_174')), quiet: true, available: !this.busy, onAction: () => this.discardDraft() })
            if (this.serverId) FormAction({ label: this.localized($r('app.string.settings_delete_service_543')), quiet: true, destructive: true, available: !this.busy, onAction: () => { this.confirmDelete = true; } })
            if (this.confirmDelete) {
              Text(this.localized($r('app.string.settings_remove_the_mcp_configuration_from_this_device_the_mcp_service_and_544'))).fontSize(ComponentMetrics.typeBody).fontColor($r('app.color.text_primary'))
              Row({ space: ComponentMetrics.spaceSm }) {
                FormAction({ label: this.localized($r('app.string.settings_cancel_180')), onAction: () => { this.confirmDelete = false; } })
                FormAction({ label: this.localized($r('app.string.settings_confirm_delete_405')), destructive: true, busy: this.busy, onAction: () => { this.remove(); } })
              }
            }
          } else {
            // Reloads keep the current list on screen; the spinner only covers the first read.
            if (this.loading && this.servers.length === 0) {
              Row({ space: ComponentMetrics.spaceSm }) {
                LoadingProgress().width(20).height(20)
                Text(this.loadingMessage).fontSize(ComponentMetrics.typeCaption).fontColor($r('app.color.text_secondary'))
              }.width('100%')
            } else if (this.servers.length === 0 && !this.error) {
              Column({ space: ComponentMetrics.spaceMd }) {
                WorkbenchIcon({ name: 'server', iconSize: ComponentMetrics.spaceXl, color: $r('app.color.text_muted') })
                Text(this.localized($r('app.string.settings_add_an_mcp_service_for_this_device_546'))).fontSize(ComponentMetrics.typeBody)
                  .lineHeight(ComponentMetrics.lineBody).fontColor($r('app.color.text_secondary')).width('100%')
                FormAction({ actionId: 'mcp-add', label: this.localized($r('app.string.settings_add_service_153')), icon: 'plus', primary: true,
                  available: !this.busy && this.targetValid, onAction: () => this.open() })
              }.id('mcp-empty').width('100%').padding({ top: ComponentMetrics.spaceXl, bottom: ComponentMetrics.spaceSection }).alignItems(HorizontalAlign.Start)
            } else {
              Column() {
                ForEach(this.servers, (server: DeviceMcpServer) => {
                  this.serverRow(server)
                }, (server: DeviceMcpServer) => server.id + ':' + server.revision)
              }.width('100%').border({ width: { top: 0.5 }, color: $r('app.color.settings_divider') })
            }

          }
          if (this.editing && !this.editable) Text(this.localized($r('app.string.settings_this_service_uses_configuration_that_this_form_cannot_edit_modify_547'))).fontSize(ComponentMetrics.typeCaption).fontColor($r('app.color.text_secondary'))
          if (this.error) {
            Text(this.error).id('mcp-error').fontSize(ComponentMetrics.typeCaption).lineHeight(ComponentMetrics.lineCaption).fontColor($r('app.color.error_color')).width('100%')
            if (!this.editing) FormAction({ label: this.localized($r('app.string.settings_reload_148')), quiet: true, available: !this.loading && this.targetValid, onAction: (): void => { this.reload(); } })
          }

        }.width('100%').padding({ left: ComponentMetrics.pageInset, right: ComponentMetrics.pageInset, bottom: ComponentMetrics.spaceXl }).alignItems(HorizontalAlign.Start)
      }.width('100%').layoutWeight(1).align(Alignment.TopStart)
    }.id('mcp-page').width('100%').height('100%').backgroundColor($r('app.color.settings_background'))
      .constraintSize({ maxWidth: settingsContentMaxWidth(this.editing ? 'form' : 'list') })
  }
}
