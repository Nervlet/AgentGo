import { MACHINE_INSTRUCTIONS_PATH } from '../../../shared/model/RuntimeEnvironment';
import { SettingsSaveBar } from './SettingsSaveBar';
import { common } from '@kit.AbilityKit';
import { inputMethod } from '@kit.IMEKit';
import { HostProfile } from '../../../core/ssh/HostProfile';
import { MachineInstructionsRuntime } from '../../../core/instructions/MachineInstructionsRuntime';
import { MachineInstructionsTarget, MachineInstructionsDocument, MachineInstructionsError, resolveInstructionsTarget,
  instructionsTargetKey, instructionsContentBytes, copyInstructionsDocument, InstructionsReadCancellation } from '../../../core/instructions/MachineInstructionsModels';
import { EditorStatus, editorLeaveDecision } from '../../../shared/model/EditorStatus';
import { WorkbenchIcon } from '../../../shared/components/WorkbenchIcon';
import { SettingsHeader } from './SettingsHeader';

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
  @State private leaveConfirm: boolean = false;
  @State private otherDraftCount: number = 0;
  private drafts: Map<string, InstructionsDraft> = new Map<string, InstructionsDraft>();
  private notifications: Map<string, MachineInstructionsDocument> = new Map<string, MachineInstructionsDocument>();
  private stopWatching?: () => void;
  private active: boolean = false;
  private request: number = 0;
  private readCancellation?: InstructionsReadCancellation;
  private pendingLeave: number = 0;
  private editorScroller: Scroller = new Scroller();

  aboutToAppear(): void {
    this.active = true;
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
    if (!this.active || this.saving() || this.leaveConfirm) return;
    const targets = this.targets(); const selected = targets.find((target: MachineInstructionsTarget) => target.targetId === this.targetId);
    if (selected && instructionsTargetKey(selected) === this.targetKey) return;
    this.keepDraft();
    if (!selected && targets.length === 0) {
      this.targetId = ''; this.targetKey = ''; this.loaded = false; this.content = ''; this.error = ''; this.notice = '';
      this.reportEditorState(); return;
    }
    this.openTarget(selected ?? targets[0]);
  }
  private targetOptions(): SelectOption[] { return this.targets().map((target: MachineInstructionsTarget): SelectOption => ({ value: target.host ? target.targetName + ' · ' + target.host.username + '@' + target.host.hostname : target.targetName })); }
  private saving(): boolean { return this.busy && this.action === 'save'; }
  private dirty(): boolean { return this.loaded && this.content !== this.original.content; }
  private editorStatus(): EditorStatus {
    let dirty = this.dirty();
    this.drafts.forEach((draft: InstructionsDraft, key: string): void => { if (key !== this.targetKey && draft.loaded && draft.content !== draft.document.content) dirty = true; });
    return { dirty, busy: this.saving() };
  }
  private reportEditorState(): void {
    if (!this.active) return;
    let count = 0;
    this.drafts.forEach((draft: InstructionsDraft, key: string): void => { if (key !== this.targetKey && draft.loaded && draft.content !== draft.document.content) count += 1; });
    this.otherDraftCount = count; this.onEditorState(this.editorStatus());
  }
  private keepDraft(): void {
    if (!this.targetKey) return;
    const draft = new InstructionsDraft(); draft.document = copyInstructionsDocument(this.original); draft.content = this.content;
    draft.loaded = this.loaded; draft.changedOutside = this.changedOutside;
    draft.comparison = this.comparisonReady ? copyInstructionsDocument(this.comparison) : undefined;
    this.drafts.set(this.targetKey, draft);
  }
  private applyDocument(document: MachineInstructionsDocument): void {
    this.original = copyInstructionsDocument(document); this.content = document.content; this.loaded = true;
    this.changedOutside = false; this.comparisonReady = false; this.error = ''; this.reportEditorState();
  }
  private openTarget(target: MachineInstructionsTarget): void {
    this.cancelRead();
    this.targetId = target.targetId; this.targetKey = instructionsTargetKey(target);
    this.error = ''; this.notice = ''; this.changedOutside = false; this.comparisonReady = false;
    const draft = this.drafts.get(this.targetKey);
    if (draft?.loaded) {
      this.original = copyInstructionsDocument(draft.document); this.content = draft.content; this.loaded = true;
      this.changedOutside = draft.changedOutside;
      if (draft.comparison) { this.comparison = copyInstructionsDocument(draft.comparison); this.comparisonReady = true; }
      this.receiveNotification(); this.reportEditorState(); return;
    }
    this.loaded = false; this.content = ''; this.original = { path: '', content: '', revision: '', exists: false };
    this.read();
  }
  private selectMachine(index: number): void {
    if (this.saving() || this.leaveConfirm) return;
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
    if (this.busy || this.leaveConfirm || !this.targetId) return;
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
    if (this.busy || this.leaveConfirm || !this.canSave()) return;
    let target: MachineInstructionsTarget;
    try { target = this.target(); } catch (error) { this.error = (error as Error).message; this.contextChanged(); return; }
    const key = this.targetKey; const request = ++this.request;
    const content = this.content; const revision = this.original.revision;
    this.action = 'save'; this.busy = true; this.reportEditorState(); this.error = ''; this.notice = ''; this.dismissKeyboard();
    try {
      const document = await MachineInstructionsRuntime.write(target, content, revision);
      if (!this.currentRequest(request, key)) return;
      this.applyDocument(document); this.notice = '已保存机器指令，下一轮任务生效。'; this.keepDraft();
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
  private back(): void { if (this.leaveConfirm) this.cancelLeave(); else this.tryLeave(0); }
  private tryLeave(requestId: number): void {
    const decision = editorLeaveDecision(this.editorStatus());
    if (decision === 'busy') {
      this.notice = '正在保存机器指令，完成后可离开。';
      if (requestId > 0) this.onLeaveCancelled(requestId); return;
    }
    this.cancelRead();
    this.dismissKeyboard();
    if (decision === 'confirm') { this.pendingLeave = requestId; this.leaveConfirm = true; return; }
    if (requestId > 0) this.onLeaveAllowed(requestId); else this.onClose();
  }
  private cancelLeave(): void { const request = this.pendingLeave; this.pendingLeave = 0; this.leaveConfirm = false; if (request > 0) this.onLeaveCancelled(request); this.contextChanged(); }
  private discardAndLeave(): void {
    const request = this.pendingLeave; this.pendingLeave = 0; this.leaveConfirm = false;
    this.drafts.clear(); this.content = this.original.content; this.reportEditorState();
    if (request > 0) this.onLeaveAllowed(request); else this.onClose();
  }
  @Builder private noticeArea() {
    if (this.busy) {
      Row({ space: 8 }) { LoadingProgress().width(18).height(18).color(this.accent)
        Text(this.action === 'save' ? '正在保存机器指令…' : '正在读取机器指令…').fontSize(12).fontColor($r('app.color.text_secondary')).layoutWeight(1)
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
  @Builder private editor() {
    Column({ space: 12 }) {
      Text('选择机器').fontSize(12).fontColor($r('app.color.text_secondary'))
      Select(this.targetOptions()).id('instructions-machine').width('100%').height(44).borderRadius(8)
        .selected(this.targets().findIndex((target: MachineInstructionsTarget) => target.targetId === this.targetId))
        .value(this.targetOptions()[this.targets().findIndex((target: MachineInstructionsTarget) => target.targetId === this.targetId)]?.value ?? '选择机器')
        .font({ size: 13 }).fontColor($r('app.color.text_primary')).backgroundColor($r('app.color.raised_background'))
        .enabled(!this.saving() && !this.leaveConfirm).onSelect((index: number) => this.selectMachine(index))
      Row({ space: 8 }) {
        WorkbenchIcon({ name: 'file', iconSize: 17, color: this.accent })
        Text(this.loaded ? this.original.path : this.targetId === 'local' ? '本机应用存储 / AGENTS.md' : MACHINE_INSTRUCTIONS_PATH)
          .fontSize(12).lineHeight(18).fontFamily('monospace').fontColor($r('app.color.text_secondary')).layoutWeight(1).copyOption(CopyOptions.LocalDevice)
      }.width('100%')
      Text(this.targetId === 'local' ? '用于本机运行的所有全局会话。' : '用于这台机器当前 SSH 登录用户的所有项目会话。')
        .fontSize(12).lineHeight(18).fontColor($r('app.color.text_secondary')).width('100%')
      this.noticeArea()
      if (this.loaded) {
        if (!this.original.exists) Text('这台机器还没有通用指令。填写后保存即可创建 AGENTS.md。').fontSize(12).lineHeight(18).fontColor($r('app.color.text_secondary')).width('100%')
        if (this.comparisonReady) this.comparisonView()
        Row() {
          Text(this.dirty() ? '草稿 · 未保存' : '机器指令').fontSize(12).fontColor(this.dirty() ? this.accent : $r('app.color.text_secondary')).layoutWeight(1)
          Text(this.bytesLabel()).fontSize(10).fontColor($r('app.color.text_muted'))
        }.width('100%')
        TextArea({ text: this.content, placeholder: '写下代码风格、常用命令和协作要求…' }).id('instructions-content')
          .height(Math.max(250, Math.min(420, this.viewportWidth * 0.5))).width('100%').fontSize(13).fontFamily('monospace')
          .maxLength(131072).borderRadius(10).padding(12).backgroundColor($r('app.color.raised_background')).fontColor($r('app.color.text_primary'))
          .enabled(!this.saving() && !this.leaveConfirm).onChange((value: string) => { this.content = value; this.notice = ''; })
        if (this.validationMessage()) Text(this.validationMessage()).fontSize(11).lineHeight(17).fontColor($r('app.color.error_color')).width('100%')
      }
      SettingsSaveBar({ actionId: 'instructions-save', label: this.original.exists ? '保存修改' : '创建 AGENTS.md',
        status: this.dirty() ? '有未保存的更改' : this.loaded && this.original.exists ? '已保存' : '',
        actionEnabled: !this.busy && !this.leaveConfirm && this.canSave(), busy: this.saving(), onSave: () => this.save() })
      Button(this.loaded ? '重新读取内容' : '重试读取', { type: ButtonType.Normal }).id('instructions-reload').height(44).fontSize(13).borderRadius(10)
        .padding({ left: 12, right: 12 }).backgroundColor(Color.Transparent).fontColor($r('app.color.text_secondary'))
        .enabled(!this.busy && !this.leaveConfirm).onClick(() => this.read())
      Text('项目目录里的 AGENTS.md 会自动读取，无需在设置里单独配置。').fontSize(11).lineHeight(17).fontColor($r('app.color.text_muted')).width('100%')
      if (this.otherDraftCount > 0) Text('另有 ' + this.otherDraftCount + ' 台机器的未保存草稿，切换机器可继续编辑。')
        .fontSize(11).lineHeight(17).fontColor(this.accent).width('100%')
    }.width('100%').padding(14).borderRadius(14).border({ width: 1, radius: 14, color: $r('app.color.divider_color') })
      .backgroundColor($r('app.color.panel_background')).alignItems(HorizontalAlign.Start)
  }
  build() {
    Column() {
      SettingsHeader({ title: '机器指令', description: '为同一台机器上的会话设置通用指令。', backVisible: this.rootBackVisible,
        actionEnabled: !this.saving() && !this.leaveConfirm, onBack: () => this.back() })
      if (this.leaveConfirm) {
        Column({ space: 8 }) {
          Text('还有未保存的机器指令草稿').fontSize(14).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary'))
          Row({ space: 8 }) {
            Button('继续编辑', { type: ButtonType.Normal }).id('instructions-keep-editing').height(44).layoutWeight(1).borderRadius(8)
              .backgroundColor($r('app.color.raised_background')).fontColor($r('app.color.text_primary')).onClick(() => this.cancelLeave())
            Button('放弃并离开', { type: ButtonType.Normal }).id('instructions-discard').height(44).layoutWeight(1).borderRadius(8)
              .backgroundColor($r('app.color.raised_background')).fontColor($r('app.color.error_color')).onClick(() => this.discardAndLeave())
          }.width('100%')
        }.width('100%').padding(12).alignItems(HorizontalAlign.Start).backgroundColor($r('app.color.panel_background'))
      }
      Scroll(this.editorScroller) {
        Column({ space: 12 }) {
          this.editor()
        }.width('100%').constraintSize({ maxWidth: 760 }).padding({ left: 20, right: 20, bottom: 24 }).alignItems(HorizontalAlign.Start)
      }.width('100%').layoutWeight(1).align(Alignment.TopStart).scrollBar(BarState.Auto)
    }.id('agents-instructions-page').width('100%').height('100%').backgroundColor($r('app.color.app_background'))
  }
}
