import { localized } from '../../../shared/i18n/Localization';
import { WindowHeader } from '../../../shared/components/WindowHeader';
import { common } from '@kit.AbilityKit';
import { pasteboard } from '@kit.BasicServicesKit';
import { util } from '@kit.ArkTS';
import { HostProfile } from '../../../core/ssh/HostProfile';
import { CredentialInfo } from '../../../core/credentials/Credential';
import { PortForwardRuntime } from '../../../core/forwarding/PortForwardRuntime';
import { ApplicationWorkspace } from '../../../core/application/ApplicationWorkspace';
import { PortForwardRule, PortForwardView, forwardActive } from '../../../core/forwarding/PortForwarding';
import { PortForwardPanelState, PortForwardDraft, PortForwardDraftPatch, draftForwardRule, forwardEndpoint, forwardBrowserUrl } from '../model/PortForwardPanelState';
import { SshConnectionPane } from '../../connections/components/SshConnectionPane';
import { ComponentMetrics as M } from '../../../shared/model/ComponentMetrics';
import { PortForwardEditor } from './PortForwardEditor';
import { PortForwardRow } from './PortForwardRow';
import { WorkbenchIcon } from '../../../shared/components/WorkbenchIcon';
import { IconButton } from '../../../shared/components/IconButton';
import { FormFeedback } from '../../../shared/components/FormFeedback';

@Component
export struct PortForwardingPane {
  @Prop topReserved: number = 0;
  @StorageProp('appLanguageRevision') private appLanguageRevision: number = 0;
  private localized(resource: Resource, ...args: Array<string | number>): string {
    this.appLanguageRevision;
    return localized(resource, ...args);
  }

  @Prop @Watch('hostChanged') host: HostProfile;
  @Prop credentials: CredentialInfo[] = [];
  @ObjectLink drafts: PortForwardPanelState;
  actions?: ApplicationWorkspace;
  @Prop @Watch('back') backRequest: number = 0;
  onReturnChat: () => void = (): void => {};
  @StorageProp('appAccentColor') private accent: string = '#355ADB';
  @State private views: PortForwardView[] = [];
  @State private paneWidth: number = 320;
  @State private error: string = '';
  @State private authId: string = '';
  private lastHostId: string = '';
  private unsubscribe?: () => void;
  aboutToAppear(): void {
    this.lastHostId = this.host.id;
    this.refresh(); this.unsubscribe = PortForwardRuntime.manager().subscribe((): void => this.refresh());
  }
  aboutToDisappear(): void { this.unsubscribe?.(); }
  private hostChanged(): void {
    if (this.lastHostId !== this.host.id) { this.error = ''; this.authId = ''; this.lastHostId = this.host.id; }
  }
  private refresh(): void {
    this.views = PortForwardRuntime.manager().list();
    if (this.authId && (!this.authView() || ['ready', 'error', 'closed', 'idle'].includes(this.authView()!.state.phase))) this.authId = '';
  }
  private visibleRules(): PortForwardView[] { return this.views.filter((view: PortForwardView) => view.rule.hostId === this.host.id); }
  private draft(): PortForwardDraft | undefined { return this.drafts.get(this.host.id); }
  private authView(): PortForwardView | undefined { return this.visibleRules().find((view: PortForwardView) => view.rule.id === this.authId); }
  private wide(): boolean { return this.paneWidth >= M.formMaxWidth; }
  private back(): void {
    if (this.draft()) this.cancelEdit();
    else if (this.authId) this.authId = '';
    else this.onReturnChat();
  }
  private change(patch: PortForwardDraftPatch): void { this.drafts.update(this.host.id, patch); this.error = ''; }
  private edit(rule?: PortForwardRule): void { this.error = ''; this.drafts.begin(this.host.id, rule?.id ?? util.generateRandomUUID(), rule); }
  private cancelEdit(): void {
    const hostId = this.host.id;
    if (!this.drafts.dirty(hostId)) { this.drafts.discard(hostId); return; }
    this.getUIContext().showAlertDialog({ title: this.localized($r('app.string.workspace_discard_unsaved_forwarding_changes')), message: this.localized($r('app.string.workspace_saved_rules_and_active_forwarding_are_not_affected')),
      primaryButton: { value: this.localized($r('app.string.workspace_keep_editing')), action: (): void => {} },
      secondaryButton: { value: this.localized($r('app.string.workspace_discard_changes')), action: (): void => { this.drafts.discard(hostId); this.error = ''; } } });
  }
  private portError(value: string, optional: boolean = false): string {
    if (optional && !value.trim()) return '';
    return /^\d+$/.test(value.trim()) && Number(value) >= 1 && Number(value) <= 65535 ? '' : this.localized($r('app.string.workspace_enter_a_whole_number_from_1_to_65535'));
  }
  private operations(): ApplicationWorkspace {
    if (!this.actions) throw new Error(this.localized($r('app.string.workspace_workspace_operations_are_not_ready_yet')));
    return this.actions;
  }
  private async save(): Promise<void> {
    const draft = this.draft(); if (!draft) return;
    if (this.portError(draft.targetPort) || this.portError(draft.listenPort, true)) { this.error = this.localized($r('app.string.workspace_check_the_port_number')); return; }
    try {
      const rule = draftForwardRule(draft);
      await this.operations().saveForward(rule, draft.expectedRevision); this.drafts.discard(draft.hostId); this.error = '';
      if (!draft.existing) await this.start(rule.id);
    } catch (error) { this.error = (error as Error).message; }
  }
  private async start(id: string): Promise<void> {
    const hostId = this.host.id;
    try {
      this.error = ''; await this.operations().startForward(id);
      if (this.host.id === hostId && PortForwardRuntime.manager().connection(id)) this.authId = id;
    } catch (error) { if (this.host.id === hostId) this.error = (error as Error).message; }
  }
  private operate(view: PortForwardView): void {
    if (view.state.requiresInteraction) this.authId = view.rule.id;
    else if (forwardActive(view.state)) {
      try { this.operations().stopForward(view.rule.id); } catch (error) { this.error = (error as Error).message; }
    }
    else this.start(view.rule.id);
  }
  private remove(rule: PortForwardRule): void {
    this.getUIContext().showAlertDialog({ title: this.localized($r('app.string.workspace_delete_rule_question'), rule.name), message: this.localized($r('app.string.workspace_stop_this_forwarding_and_delete_its_rule_remote')),
      primaryButton: { value: this.localized($r('app.string.workspace_cancel')), action: (): void => {} }, secondaryButton: { value: this.localized($r('app.string.workspace_delete_2')), action: (): void => {
        try { this.operations().removeForward(rule.id, JSON.stringify(rule)); } catch (error) { this.error = (error as Error).message; }
      } } });
  }
  private address(rule: PortForwardRule): string {
    return forwardEndpoint(rule.direction === 'local' ? '127.0.0.1' : rule.bindAddress === '0.0.0.0' ? this.host.hostname : rule.bindAddress, rule.listenPort);
  }
  private async copy(rule: PortForwardRule): Promise<void> {
    try {
      await pasteboard.getSystemPasteboard().setData(pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, this.address(rule)));
      this.getUIContext().getPromptAction().showToast({ message: this.localized($r('app.string.workspace_forwarding_address_copied')) });
    } catch (_) { this.error = this.localized($r('app.string.workspace_could_not_copy_try_again')); }
  }
  private async openBrowser(rule: PortForwardRule): Promise<void> {
    const url = forwardBrowserUrl(rule); if (!url) return;
    try { await (this.getUIContext().getHostContext() as common.UIAbilityContext).openLink(url); }
    catch (_) { this.error = this.localized($r('app.string.workspace_could_not_open_the_browser_copy_the_address')); }
  }
  @Builder private icon(name: string, label: string, id: string, action: () => void) {
    IconButton({ icon: name, label: label, buttonId: id, onAction: action })
  }
  @Builder private panelToolbar() {
    WindowHeader({ separatorWidth: 0.5 }) {
      Row({ space: M.spaceXs }) {
        if (this.draft()) this.icon('chevron-left', this.localized($r('app.string.workspace_back_to_ports')), 'ports-editor-back', (): void => this.cancelEdit())
        else if (this.authId) this.icon('chevron-left', this.localized($r('app.string.workspace_back_to_ports')),
          'ports-auth-back', (): void => { this.authId = ''; })
        else WorkbenchIcon({ name: 'server', iconSize: M.iconInline, color: $r('app.color.text_secondary') })
        Column({ space: M.spaceXs }) {
          Text(this.host.name).fontSize(M.typeBody).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary'))
            .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
          if (this.draft()) Text(this.draft()!.existing ? this.localized($r('app.string.workspace_edit_forwarding')) : this.localized($r('app.string.workspace_forwarded_ports'))).fontSize(M.typeCaption).fontColor($r('app.color.text_secondary'))
        }.layoutWeight(1).alignItems(HorizontalAlign.Start)
        if (!this.draft() && !this.authId) {
          Text(this.visibleRules().length.toString()).fontSize(M.typeCaption).fontColor($r('app.color.text_muted'))
          IconButton({ icon: 'plus', label: this.localized($r('app.string.workspace_forwarded_ports')), buttonId: 'ports-add',
            available: !this.host.removed, onAction: (): void => this.edit() })
        }
      }.width('100%').constraintSize({ minHeight: M.touchSize }).padding({ left: M.spaceMd, right: M.spaceXs + this.topReserved })
    }
  }
  @Builder private tableHeader() {
    Row({ space: M.spaceSm }) {
      Text($r('app.string.workspace_port_name')).layoutWeight(1).fontSize(M.typeCaption).fontColor($r('app.color.text_muted'))
      Text($r('app.string.workspace_forwarding_address')).layoutWeight(1.5).fontSize(M.typeCaption).fontColor($r('app.color.text_muted'))
      Text($r('app.string.workspace_target')).layoutWeight(1.3).fontSize(M.typeCaption).fontColor($r('app.color.text_muted'))
      Text($r('app.string.workspace_status')).width(M.touchSize + M.spaceLg).fontSize(M.typeCaption).fontColor($r('app.color.text_muted'))
      Text($r('app.string.workspace_actions')).width(M.touchSize * 3).fontSize(M.typeCaption).fontColor($r('app.color.text_muted'))
    }.width('100%').padding({ left: M.spaceMd, right: M.spaceXs, top: M.spaceSm, bottom: M.spaceSm })
      .backgroundColor($r('app.color.component_inset'))
  }
  build() {
    Column() {
      if (this.host.localEnvironment !== 'hishell') this.panelToolbar()
      if (this.host.localEnvironment === 'hishell') {
        Text($r('app.string.workspace_hishell_ports')).fontSize(M.typeBody).fontColor($r('app.color.text_secondary')).padding(M.spaceMd)
      } else if (this.authView()?.state.requiresInteraction) {
        SshConnectionPane({ host: this.host, state: this.authView()!.state, credentials: this.credentials, allowCredentialManagement: false,
          selectedCredentialId: this.authView()!.state.credentialId ?? '', credentialBusy: this.authView()!.state.credentialBusy ?? false,
          authActionLabel: this.localized($r('app.string.workspace_authenticate_and_start_forwarding')), onTrust: (): void => { PortForwardRuntime.manager().connection(this.authId)?.trust(); },
          onAuthenticate: (kind: string, secret: string, passphrase: string): void => { PortForwardRuntime.manager().connection(this.authId)?.authenticate(kind, secret, passphrase); },
          onSelectCredential: (credential: CredentialInfo): void => { PortForwardRuntime.manager().connection(this.authId)?.selectCredential(credential.id, credential.kind); },
          onUseSaved: (): void => { PortForwardRuntime.manager().connection(this.authId)?.useSaved(true); },
          onCancel: (): void => { try { this.operations().stopForward(this.authId); this.authId = ''; }
            catch (error) { this.error = (error as Error).message; } } }).layoutWeight(1)
      } else if (this.draft()) {
        Scroll() {
          PortForwardEditor({ draft: this.draft()!, dirty: this.drafts.dirty(this.host.id), editable: !this.host.removed, error: this.error,
            onChange: (patch: PortForwardDraftPatch): void => this.change(patch), onSave: (): void => { this.save(); } })
        }.layoutWeight(1).width('100%').align(Alignment.TopStart).scrollBar(BarState.Auto)
      } else {
        if (this.error || PortForwardRuntime.manager().loadError) {
          Row() { FormFeedback({ message: this.error || PortForwardRuntime.manager().loadError, error: true }) }.width('100%').padding(M.spaceMd)
        }
        if (this.wide() && this.visibleRules().length) this.tableHeader()
        List() {
          if (!this.visibleRules().length) ListItem() {
            Column({ space: M.spaceSm }) {
              Text(this.host.removed ? this.localized($r('app.string.workspace_ssh_host_removed')) : this.localized($r('app.string.workspace_no_forwarded_ports_yet'))).fontSize(M.typeBody).fontColor($r('app.color.text_primary'))
              Text($r('app.string.workspace_tap_at_the_top_right_to_forward_a'))
                .fontSize(M.typeCaption).lineHeight(M.lineCaption).fontColor($r('app.color.text_secondary'))
            }.width('100%').padding(M.spaceXl).alignItems(HorizontalAlign.Start)
          }
          // Each view is an immutable snapshot; replace only rows whose rule or connection state changed.
          ForEach(this.visibleRules(), (view: PortForwardView) => { ListItem() { PortForwardRow({ view, wide: this.wide(), address: this.address(view.rule),
            onCopy: (): void => { this.copy(view.rule); }, onOpenBrowser: (): void => { this.openBrowser(view.rule); },
            onEdit: (): void => this.edit(view.rule), onRemove: (): void => this.remove(view.rule),
            onOperate: (): void => this.operate(view) }) } }, (view: PortForwardView) => JSON.stringify(view))
        }.layoutWeight(1).width('100%').scrollBar(BarState.Auto)
        Text($r('app.string.workspace_forwarding_is_shared_by_sessions_on_this_host'))
          .fontSize(M.typeCaption).lineHeight(M.lineCaption).fontColor($r('app.color.text_muted')).padding(M.spaceMd).width('100%')
      }
    }.width('100%').height('100%').backgroundColor($r('app.color.panel_background'))
      .onAreaChange((_old: Area, area: Area): void => { if (Number(area.width) > 0) this.paneWidth = Number(area.width); })
  }
}
