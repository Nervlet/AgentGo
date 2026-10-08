import { SettingsDrafts } from '../../../core/storage/SettingsDrafts';
import { MACHINE_INSTRUCTIONS_PATH } from '../../../shared/model/RuntimeEnvironment';
import { ComponentMetrics as M } from '../../../shared/model/ComponentMetrics';
import { SettingsSaveBar } from './SettingsSaveBar';
import { common } from '@kit.AbilityKit';
import { inputMethod } from '@kit.IMEKit';
import { HostProfile } from '../../../core/ssh/HostProfile';
import { MachineInstructionsRuntime } from '../../../core/instructions/MachineInstructionsRuntime';
import { MachineInstructionsTarget, MachineInstructionsDocument, MachineInstructionsError, resolveInstructionsTarget,
  instructionsTargetKey, instructionsContentBytes, copyInstructionsDocument, InstructionsReadCancellation } from '../../../core/instructions/MachineInstructionsModels';
import { EditorStatus } from '../../../shared/model/EditorStatus';
import { WorkbenchIcon } from '../../../shared/components/WorkbenchIcon';
import { SettingsHeader } from './SettingsHeader';
import { SettingsDevicePicker } from './SettingsDevicePicker';

class InstructionsDraft {
  document: MachineInstructionsDocument = { path: '', content: '', revision: '', exists: false };
  content: string = '';
  loaded: boolean = false;
  changedOutside: boolean = false;
  comparison?: MachineInstructionsDocument;
}

@Component
export struct AgentsInstructionsPage {
  @Prop @Watch('contextChanged') hosts: HostProfile[] = [];
  @Prop viewportWidth: number = 700;
  @Prop rootBackVisible: boolean = true;
  @Prop @Watch('requestLeave') leaveRequest: number = 0;
  @Prop @Watch('onBackRequest') backRequest: number = 0;
  onEditorState: (status: EditorStatus) => void = (_status: EditorStatus): void => {};
  onLeaveAllowed: (requestId: number) => void = (_id: number): void => {};
  onLeaveCancelled: (requestId: number) => void = (_id: number): void => {};
  onClose: () => void = (): void => {};
  @StorageProp('appAccentColor') private accent: string = '#355ADB';
  @StorageProp('appAccentBackground') private accentBackground: string = '#E9EEFC';
  @StorageProp('appAccentContent') private accentContent: string = '#FFFFFF';
  @State private fileInfoExpanded: boolean = false;
  @State private editorViewportHeight: number = 480;
  @State private editorContextHeight: number = 128;
  @State private targetId: string = '';
  @State private targetKey: string = '';
  @State private original: MachineInstructionsDocument = { path: '', content: '', revision: '', exists: false };
  @State @Watch('reportEditorState') private content: string = '';
  @State private loaded: boolean = false;
  @State @Watch('reportEditorState') private busy: boolean = false;
  @State @Watch('reportEditorState') private action: string = '';
  @State private error: string = '';
  @State private notice: string = '';
  @State private changedOutside: boolean = false;
  @State private comparisonReady: boolean = false;
  @State private comparison: MachineInstructionsDocument = { path: '', content: '', revision: '', exists: false };
  @State private otherDraftCount: number = 0;
  private drafts: Map<string, InstructionsDraft> = new Map<string, InstructionsDraft>();
  private notifications: Map<string, MachineInstructionsDocument> = new Map<string, MachineInstructionsDocument>();
  private stopWatching?: () => void;
  private active: boolean = false;
  private restoringDraft: boolean = false;
  private request: number = 0;
  private readCancellation?: InstructionsReadCancellation;
  private editorScroller: Scroller = new Scroller();

  aboutToAppear(): void {
    this.active = true;
    SettingsDrafts.keys('instructions/draft/').forEach((key: string): void => {
      const draft = SettingsDrafts.read<InstructionsDraft>(key);
      if (draft) this.drafts.set(key.slice('instructions/draft/'.length), draft);
    });
    this.targetId = SettingsDrafts.get('instructions/target') ?? '';
    MachineInstructionsRuntime.configure(this.getUIContext().getHostContext() as common.UIAbilityContext);
    this.stopWatching = MachineInstructionsRuntime.subscribe((target: MachineInstructionsTarget, document: MachineInstructionsDocument): void => {
      const key = instructionsTargetKey(target);
      this.notifications.set(key, copyInstructionsDocument(document));
      if (key === this.targetKey && !this.busy) this.receiveNotification();
      else if (key !== this.targetKey) {
        const draft = this.drafts.get(key);
        if (draft && draft.loaded && draft.document.revision !== document.revision) {
          if (draft.content !== draft.document.content) draft.changedOutside = true;
          else { draft.document = copyInstructionsDocument(document); draft.content = document.content; }
        }
      }
    });
    this.contextChanged();
    if (!this.busy && this.targetKey && !this.loaded) this.read();
    this.reportEditorState();
  }
  aboutToDisappear(): void {
    this.keepDraft(); SettingsDrafts.flush();
    this.active = false; this.cancelRead(); this.request += 1; this.stopWatching?.(); this.stopWatching = undefined;
    this.onEditorState({ dirty: false, busy: false });
  }
  private targets(): MachineInstructionsTarget[] {
    const result: MachineInstructionsTarget[] = [resolveInstructionsTarget(this.hosts, 'local')];
    for (const host of this.hosts) {
      if (host.removed) continue;
      try { result.push(resolveInstructionsTarget(this.hosts, host.id)); } catch (_) {}
    }
    return result;
  }
  private target(): MachineInstructionsTarget { return resolveInstructionsTarget(this.hosts, this.targetId); }
  private contextChanged(): void {
    if (!this.active || this.saving()) return;
    const targets = this.targets(); const selected = targets.find((target: MachineInstructionsTarget) => target.targetId === this.targetId);
    if (selected && instructionsTargetKey(selected) === this.targetKey) return;
    this.keepDraft();
    if (!selected && targets.length === 0) {
      this.targetId = ''; this.targetKey = ''; this.loaded = false; this.content = ''; this.error = ''; this.notice = '';
      this.reportEditorState(); return;
    }
    this.openTarget(selected ?? targets[0]);
  }
  private targetOptions(): SelectOption[] { return this.targets().map((target: MachineInstructionsTarget): SelectOption => ({ value: target.host ? target.targetName + ' · SSH' : '本机' })); }
  private saving(): boolean { return this.busy && this.action === 'save'; }
  private dirty(): boolean { return this.loaded && this.content !== this.original.content; }
  private editorStatus(): EditorStatus {
    let dirty = this.dirty();
    this.drafts.forEach((draft: InstructionsDraft, key: string): void => { if (key !== this.targetKey && draft.loaded && draft.content !== draft.document.content) dirty = true; });
    return { dirty, busy: this.saving() };
  }
  private reportEditorState(): void {
    if (!this.active) return;
    if (!this.restoringDraft && !this.busy) this.keepDraft();
    let count = 0;
    this.drafts.forEach((draft: InstructionsDraft, key: string): void => { if (key !== this.targetKey && draft.loaded && draft.content !== draft.document.content) count += 1; });
    this.otherDraftCount = count; this.onEditorState(this.editorStatus());
  }
  private keepDraft(): void {
    if (!this.targetKey || this.restoringDraft) return;
    const draft = new InstructionsDraft(); draft.document = copyInstructionsDocument(this.original); draft.content = this.content;
    draft.loaded = this.loaded; draft.changedOutside = this.changedOutside;
    draft.comparison = this.comparisonReady ? copyInstructionsDocument(this.comparison) : undefined;
    this.drafts.set(this.targetKey, draft);
    SettingsDrafts.put('instructions/target', this.targetId);
    if (this.dirty()) SettingsDrafts.put('instructions/draft/' + this.targetKey, JSON.stringify(draft));
    else SettingsDrafts.remove('instructions/draft/' + this.targetKey);
  }
  private applyDocument(document: MachineInstructionsDocument): void {
    this.original = copyInstructionsDocument(document); this.content = document.content; this.loaded = true;
    this.changedOutside = false; this.comparisonReady = false; this.error = ''; this.reportEditorState();
  }
  private openTarget(target: MachineInstructionsTarget): void {
    this.cancelRead(); this.restoringDraft = true;
    this.targetId = target.targetId; this.targetKey = instructionsTargetKey(target);
    this.error = ''; this.notice = ''; this.changedOutside = false; this.comparisonReady = false;
    const draft = this.drafts.get(this.targetKey);
    if (draft?.loaded) {
      this.original = copyInstructionsDocument(draft.document); this.content = draft.content; this.loaded = true;
      this.changedOutside = draft.changedOutside;
      if (draft.comparison) { this.comparison = copyInstructionsDocument(draft.comparison); this.comparisonReady = true; }
      this.restoringDraft = false; this.receiveNotification(); this.reportEditorState(); return;
    }
    this.loaded = false; this.content = ''; this.original = { path: '', content: '', revision: '', exists: false };
    this.restoringDraft = false; this.read();
  }
  private selectMachine(index: number): void {
    if (this.saving()) return;
    const target = this.targets()[index]; if (!target || target.targetId === this.targetId) return;
    this.dismissKeyboard(); this.keepDraft(); this.openTarget(target);
  }
  private cancelRead(): void {
    if (this.action !== 'read') return;
    this.request += 1;
    const cancellation = this.readCancellation; this.readCancellation = undefined;
    this.busy = false; this.action = ''; cancellation?.cancel(); this.reportEditorState();
  }
  private stopReading(): void {
    this.cancelRead(); this.receiveNotification();
    this.notice = '已取消读取，当前草稿已保留。'; this.contextChanged();
  }
  private currentRequest(request: number, key: string): boolean { return this.active && this.request === request && this.targetKey === key; }
  private receiveNotification(): void {
    const document = this.notifications.get(this.targetKey); if (!document || !this.loaded) return;
    this.notifications.delete(this.targetKey);
    if (document.revision === this.original.revision) return;
    if (this.dirty()) { this.changedOutside = true; this.notice = 'AGENTS.md 已在其他位置更新，你的草稿已保留。重新读取可对照合并。'; }
    else { this.applyDocument(document); this.notice = '已同步其他位置保存的 AGENTS.md。'; }
  }
  private async read(): Promise<void> {
    if (this.busy || !this.targetId) return;
    let target: MachineInstructionsTarget;
    try { target = this.target(); } catch (error) { this.error = (error as Error).message; this.contextChanged(); return; }
    const key = this.targetKey; const request = ++this.request;
    const cancellation = new InstructionsReadCancellation(); this.readCancellation = cancellation;
    this.action = 'read'; this.busy = true; this.reportEditorState(); this.error = ''; this.notice = ''; this.dismissKeyboard();
    try {
      const document = await MachineInstructionsRuntime.read(target, cancellation);
      if (!this.currentRequest(request, key)) return;
      if (this.dirty()) {
        if (document.revision === this.original.revision) { this.changedOutside = false; this.comparisonReady = false; this.notice = '已保存内容未改变，当前草稿已保留。'; }
        else { this.comparison = copyInstructionsDocument(document); this.comparisonReady = true; this.changedOutside = true; this.notice = '请对照最新内容合并草稿，然后点击“合并完成”。'; }
      } else this.applyDocument(document);
      this.keepDraft();
    } catch (error) { if (this.currentRequest(request, key)) this.error = (error as Error).message || '读取失败，请检查 SSH 连接后重试'; }
    finally {
      if (this.currentRequest(request, key)) { this.readCancellation = undefined; this.busy = false; this.action = ''; this.receiveNotification(); this.reportEditorState(); this.contextChanged(); }
    }
  }
  private validationMessage(): string { try { instructionsContentBytes(this.content); return ''; } catch (error) { return (error as Error).message; } }
  private bytesLabel(): string { try { return Math.ceil(instructionsContentBytes(this.content) / 1024) + ' / 128 KiB'; } catch (_) { return '超过限制或含无效字符'; } }
  private canSave(): boolean { return this.loaded && !this.changedOutside && !this.comparisonReady && !this.validationMessage() && (this.dirty() || !this.original.exists); }
  private async save(): Promise<void> {
    if (this.busy || !this.canSave()) return;
    let target: MachineInstructionsTarget;
    try { target = this.target(); } catch (error) { this.error = (error as Error).message; this.contextChanged(); return; }
    const key = this.targetKey; const request = ++this.request;
    const content = this.content; const revision = this.original.revision;
    this.action = 'save'; this.busy = true; this.reportEditorState(); this.error = ''; this.notice = ''; this.dismissKeyboard();
    try {
      const document = await MachineInstructionsRuntime.write(target, content, revision);
      if (!this.currentRequest(request, key)) return;
      this.applyDocument(document); this.notice = '已保存，下一轮任务生效。'; this.keepDraft(); await SettingsDrafts.flush();
    } catch (error) {
      if (this.currentRequest(request, key)) {
        this.notice = ''; this.error = (error as Error).message || '保存未完成，草稿已保留';
        if ((error as MachineInstructionsError).code === 'CONFLICT') this.changedOutside = true;
      }
    } finally {
      if (this.currentRequest(request, key)) { this.busy = false; this.action = ''; this.receiveNotification(); this.reportEditorState(); this.contextChanged(); }
    }
  }
  private acceptRemote(): void { if (!this.comparisonReady || this.busy) return; this.applyDocument(this.comparison); this.notice = '已采用最新内容。'; this.keepDraft(); }
  private mergeCompleted(): void {
    if (!this.comparisonReady || this.busy) return;
    this.original = copyInstructionsDocument(this.comparison); this.comparisonReady = false; this.changedOutside = false;
    this.error = ''; this.notice = '已更新保存基准，确认合并后的草稿后点击保存。'; this.keepDraft(); this.reportEditorState();
  }
  private dismissKeyboard(): void {
    try { this.getUIContext().getFocusController().clearFocus(); inputMethod.getController().stopInputSession().catch(() => {}); } catch (_) {}
  }
  private requestLeave(): void { this.tryLeave(this.leaveRequest); }
  private onBackRequest(): void { this.back(); }
  private back(): void { this.tryLeave(0); }
  private tryLeave(requestId: number): void {
    if (this.saving()) { if (requestId > 0) this.onLeaveCancelled(requestId); return; }
    this.cancelRead(); this.dismissKeyboard(); this.keepDraft(); SettingsDrafts.flush();
    if (requestId > 0) this.onLeaveAllowed(requestId); else this.onClose();
  }
  @Builder private noticeArea() {
    if (this.busy) {
      Row({ space: 8 }) { LoadingProgress().width(18).height(18).color(this.accent)
        Text(this.action === 'save' ? '正在保存 AGENTS.md…' : '正在读取 AGENTS.md…').fontSize(12).fontColor($r('app.color.text_secondary')).layoutWeight(1)
        if (this.action === 'read') Button('取消读取', { type: ButtonType.Normal }).id('instructions-cancel-read')
          .height(44).padding({ left: 10, right: 10 }).fontSize(12).borderRadius(8)
          .backgroundColor(Color.Transparent).fontColor(this.accent).onClick(() => this.stopReading())
      }.width('100%')
    }
    if (this.error) Text(this.error).id('instructions-error').fontSize(12).lineHeight(19).fontColor($r('app.color.error_color')).width('100%')
    if (this.changedOutside && !this.comparisonReady && !this.notice && !this.error) Text('文件已变化。重新读取后可合并，当前草稿会保留。')
      .fontSize(12).lineHeight(19).fontColor($r('app.color.warning_color')).width('100%')
    if (this.notice) Text(this.notice).id('instructions-notice').fontSize(12).lineHeight(19).fontColor(this.changedOutside ? $r('app.color.warning_color') : $r('app.color.text_secondary')).width('100%')
  }
  @Builder private comparisonView() {
    Column({ space: 8 }) {
      Row({ space: 6 }) {
        WorkbenchIcon({ name: 'diff', iconSize: 16, color: this.accent })
        Text(this.comparison.exists ? '最新内容 · 只读' : '文件已删除').fontSize(12).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary'))
      }.width('100%')
      Scroll() { Text(this.comparison.content || '（空文件）').fontSize(12).lineHeight(19).fontFamily('monospace')
        .fontColor($r('app.color.text_secondary')).copyOption(CopyOptions.LocalDevice).width('100%')
      }.height(150).width('100%').align(Alignment.TopStart).padding(10).borderRadius(8).backgroundColor($r('app.color.raised_background'))
      Text('在下面的草稿中合并需要保留的改动，再确认完成。').fontSize(11).lineHeight(17).fontColor($r('app.color.text_muted'))
      Row({ space: 8 }) {
        Button('采用最新内容', { type: ButtonType.Normal }).id('instructions-use-remote').height(44).layoutWeight(1).fontSize(12).borderRadius(8)
          .backgroundColor($r('app.color.raised_background')).fontColor($r('app.color.text_primary')).onClick(() => this.acceptRemote())
        Button('合并完成', { type: ButtonType.Normal }).id('instructions-merge-done').height(44).layoutWeight(1).fontSize(12).borderRadius(8)
          .backgroundColor(this.accentBackground).fontColor(this.accent).onClick(() => this.mergeCompleted())
      }.width('100%')
    }.width('100%').padding(12).borderRadius(10).border({ width: 1, color: $r('app.color.divider_color') }).alignItems(HorizontalAlign.Start)
  }
  private selectedTargetIndex(): number {
    return this.targets().findIndex((target: MachineInstructionsTarget): boolean => target.targetId === this.targetId);
  }
  private targetLabel(): string { return this.targetOptions()[this.selectedTargetIndex()]?.value as string ?? '选择设备'; }
  private documentPath(): string {
    return this.loaded ? this.original.path : this.targetId === 'local' ? '本机应用存储 / AGENTS.md' : MACHINE_INSTRUCTIONS_PATH;
  }
  private editorHeight(): number { return Math.max(220, this.editorViewportHeight - this.editorContextHeight - M.spaceSm); }
  @Builder private targetPicker() {
    SettingsDevicePicker({ pickerId: 'instructions-machine', options: this.targetOptions(), selectedIndex: this.selectedTargetIndex(),
      value: this.targetLabel(), viewportWidth: this.viewportWidth, available: !this.saving(),
      onSelect: (index: number): void => this.selectMachine(index) })
  }
  @Builder private fileInfo() {
    Row({ space: M.spaceSm }) {
      Text(this.targetId === 'local' ? '应用于本机的全部全局会话' : '应用于当前 SSH 用户的全部项目会话')
        .fontSize(M.typeCaption).lineHeight(M.lineCaption).fontColor($r('app.color.text_secondary')).layoutWeight(1)
      Button({ type: ButtonType.Normal }) {
        WorkbenchIcon({ name: this.fileInfoExpanded ? 'chevron-up' : 'file', iconSize: M.iconInline })
      }.id('instructions-file-info').width(M.touchSize).height(M.touchSize).padding(0).borderRadius(M.controlRadius)
        .backgroundColor(Color.Transparent).accessibilityText((this.fileInfoExpanded ? '收起' : '查看') + '文件位置和作用范围')
        .onClick((): void => { this.fileInfoExpanded = !this.fileInfoExpanded; })
    }.width('100%')
    if (this.fileInfoExpanded) {
      Column({ space: M.spaceSm }) {
        Text(this.documentPath()).fontSize(M.typeCaption).lineHeight(M.lineCaption).fontFamily('monospace')
          .fontColor($r('app.color.text_secondary')).width('100%').copyOption(CopyOptions.LocalDevice)
        Text('保存后从下一轮任务生效。项目目录中的 AGENTS.md 会自动读取，无需在此配置。')
          .fontSize(M.typeCaption).lineHeight(M.lineCaption).fontColor($r('app.color.text_muted')).width('100%')
      }.width('100%').padding({ bottom: M.spaceMd }).alignItems(HorizontalAlign.Start)
    }
  }
  @Builder private editorContext() {
    Column() {
      this.fileInfo()
      this.noticeArea()
      if (this.comparisonReady) this.comparisonView()
      Row({ space: M.spaceSm }) {
        Text('内容').fontSize(M.typeCaption).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_secondary')).layoutWeight(1)
        if (this.loaded) Text(this.bytesLabel()).fontSize(M.typeCaption).fontColor($r('app.color.text_muted'))
        Button({ type: ButtonType.Normal }) {
          WorkbenchIcon({ name: 'refresh', iconSize: M.iconInline })
        }.id('instructions-reload').width(M.touchSize).height(M.touchSize).padding(0).borderRadius(M.controlRadius)
          .backgroundColor(Color.Transparent).enabled(!this.busy)
          .accessibilityText(this.loaded ? '重新读取 AGENTS.md，保留当前草稿' : '重试读取 AGENTS.md').onClick((): void => { this.read(); })
      }.width('100%')
    }.width('100%').alignItems(HorizontalAlign.Start)
      .onAreaChange((_old: Area, area: Area): void => { this.editorContextHeight = Number(area.height); })
  }
  @Builder private editor() {
    Column({ space: 0 }) {
      this.editorContext()
      if (this.loaded) {
        TextArea({ text: this.content, placeholder: '写下代码风格、常用命令和协作要求…' }).id('instructions-content')
          .height(this.editorHeight()).width('100%').fontSize(M.typeBody).fontFamily('monospace')
          .maxLength(131072).borderRadius(M.controlRadius).padding(M.spaceLg)
          .backgroundColor($r('app.color.component_inset')).fontColor($r('app.color.text_primary'))
          .accessibilityText('AGENTS.md 内容').enabled(!this.saving())
          .onChange((value: string): void => { this.content = value; this.notice = ''; })
        if (this.validationMessage()) Text(this.validationMessage()).fontSize(M.typeCaption).lineHeight(M.lineCaption)
          .fontColor($r('app.color.error_color')).width('100%')
      }
    }.width('100%').alignItems(HorizontalAlign.Start)
  }

  build() {
    Column() {
      SettingsHeader({ title: 'AGENTS.md', backVisible: this.rootBackVisible,
        actionEnabled: !this.saving(), onBack: (): void => this.back(),
        accessory: () => { this.targetPicker(); } })
      Scroll(this.editorScroller) {
        Column() { this.editor() }.width('100%')
          .padding({ left: M.pageInset, right: M.pageInset, bottom: M.spaceSm }).alignItems(HorizontalAlign.Start)
      }.width('100%').layoutWeight(1).align(Alignment.TopStart).scrollBar(BarState.Auto)
        .onAreaChange((_old: Area, area: Area): void => { this.editorViewportHeight = Number(area.height); })
      Column() {
        if (this.otherDraftCount > 0) Text('另有 ' + this.otherDraftCount + ' 台设备的草稿')
          .fontSize(M.typeCaption).fontColor(this.accent).width('100%')
        SettingsSaveBar({ actionId: 'instructions-save', label: this.original.exists ? '保存修改' : '创建文件',
          status: this.dirty() ? '草稿自动保留，保存后生效' : this.loaded ? (this.original.exists ? '已保存' : '保存后创建 AGENTS.md') : '',
          actionEnabled: !this.busy && this.canSave(), busy: this.saving(), onSave: (): void => { this.save(); } })
      }.width('100%').padding({ left: M.pageInset, right: M.pageInset, bottom: M.spaceLg }).alignItems(HorizontalAlign.Start)
    }.id('agents-instructions-page').width('100%').height('100%').backgroundColor($r('app.color.settings_background'))
  }
}
