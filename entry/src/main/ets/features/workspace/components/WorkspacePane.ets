import { common } from '@kit.AbilityKit';
import { AgentTurnChanges } from '../../../core/agent/AgentProtocol';
import { HostProfile } from '../../../core/ssh/HostProfile';
import { SshConnectionState } from '../../../core/ssh/SshConnectionState';
import { CredentialInfo } from '../../../core/credentials/Credential';
import { CredentialRuntime } from '../../../core/credentials/CredentialRuntime';
import { SshConnectionPane } from '../../connections/components/SshConnectionPane';
import { WorkbenchIcon } from '../../../shared/components/WorkbenchIcon';
import { WorkspaceRuntime, WorkspaceHandle } from '../service/WorkspaceRuntime';
import { WorkspaceView, emptyWorkspaceView } from '../service/WorkspaceController';
import { RemoteEntry, GitChange, GitCommit, DiffLine, DiffScope, diffScopeLabel, displayPath, fileLanguage, lineDiff, parentPath } from '../model/WorkspaceModels';
import { RemoteCodeView } from './RemoteCodeView';
import { RemoteDiffPreview } from './RemoteDiffPreview';
import { RemoteReadState } from './RemoteReadState';
import { GitHistoryList } from './GitHistoryList';
import { gitHistoryListWidth } from '../model/GitHistoryPresentation';
import { WorkspaceBreadcrumbs } from './WorkspaceBreadcrumbs';
import { ChatTextSelection } from '../../chat/service/ChatTextSelection';
import { DownloadView, emptyDownloadView, downloadSize } from '../service/RemoteFileDownload';
import { ComponentMetrics } from '../../../shared/model/ComponentMetrics';
import { LocalFilesRuntime } from '../../../core/files/LocalFilesRuntime';
import { localChild } from '../../../core/files/LocalWorkspaceModels';
import { FormAction } from '../../../shared/components/FormAction';

@Component
export struct WorkspacePane {
  @Prop @Watch('syncTurnContext') taskId: string = '';
  onReadChanges: (taskId: string, turnId?: string, path?: string) => Promise<AgentTurnChanges> = async () => { throw new Error('请先连接会话'); };
  @Prop @Watch('attach') workspaceId: string = '';
  @Prop @Watch('attach') directory: string = '';
  @Prop @Watch('attach') host: HostProfile | undefined = undefined;
  @Prop @Watch('activate') kind: string = 'tree';
  @Prop @Watch('activate') visible: boolean = true;
  @Prop topReserved: number = 0;
  @StorageProp('workbenchForeground') @Watch('foregroundChanged') private foreground: boolean = true;
  onManageCredentials: () => void = (): void => {};
  @State private view: WorkspaceView = emptyWorkspaceView();
  @State private connection: SshConnectionState = { phase: 'idle', message: '', fingerprint: '', previousFingerprint: '', keyType: '', generation: 0 };
  @State private credentials: CredentialInfo[] = [];
  @State private editConnection: SshConnectionState = { phase: 'idle', message: '', fingerprint: '', previousFingerprint: '', keyType: '', generation: 0, requiresInteraction: false };
  @State private widthValue: number = 320;
  @State private query: string = '';
  @State private hidden: boolean = false;
  @State private attachError: string = '';
  @State private downloadState: DownloadView = emptyDownloadView();
  @State private localAction: string = '';
  @State private localName: string = '';
  @State private localError: string = '';
  @State private localBusy: boolean = false;
  @State private compareOpen: boolean = false;
  @State private compareLines: DiffLine[] = [];
  private handle?: WorkspaceHandle;
  private detachView?: () => void;
  private detachConnection?: () => void;
  private detachDownload?: () => void;
  private detachEditor?: () => void;
  private attachedKey: string = '';
  private fileScroller: Scroller = new Scroller();
  private changesScroller: Scroller = new Scroller();
  aboutToAppear(): void { this.attach(); }
  aboutToDisappear(): void { this.detachView?.(); this.detachConnection?.(); this.detachDownload?.(); this.detachEditor?.(); this.attachedKey = ''; }
  private attach(): void {
    const key = WorkspaceRuntime.hostKey(this.host) + '\0' + this.workspaceId + '\0' + this.directory;
    if (this.attachedKey === key) { this.activate(); return; }
    this.detachView?.(); this.detachConnection?.(); this.detachDownload?.(); this.detachEditor?.(); this.handle = undefined; this.attachedKey = key;
    this.query = ''; this.attachError = ''; this.localAction = ''; this.localName = ''; this.localError = ''; this.view = emptyWorkspaceView(); this.downloadState = emptyDownloadView();
    try {
      const handle = WorkspaceRuntime.open(this.getUIContext().getHostContext() as common.UIAbilityContext, this.host, this.workspaceId, this.directory);
      this.handle = handle;
      this.syncTurnContext();
      this.detachView = handle.controller.subscribe((view: WorkspaceView) => { this.view = view; });
      this.detachConnection = handle.connection.subscribe((state: SshConnectionState) => {
        this.connection = state;
        if (state.requiresInteraction) this.loadCredentials();
      });
      this.detachDownload = handle.download?.subscribe((view: DownloadView): void => {
        this.downloadState = view;
        if (view.busy && view.connection.requiresInteraction) this.loadCredentials();
      });
      this.detachEditor = handle.editor.subscribe((state: SshConnectionState): void => {
        this.editConnection = state; if (state.requiresInteraction) this.loadCredentials();
      });
      this.activate();
    } catch (error) { this.attachError = (error as Error).message; }
  }
  private async loadCredentials(): Promise<void> { try { this.credentials = await CredentialRuntime.vault().list(); } catch (_) { this.credentials = []; } }
  private syncTurnContext(): void {
    const taskId = this.taskId;
    if (!taskId) return;
    this.handle?.controller.setTurnContext(taskId, (turnId?: string, path?: string): Promise<AgentTurnChanges> => this.onReadChanges(taskId, turnId, path));
    if (this.visible && this.kind === 'diff') this.handle?.controller.activate('diff');
  }
  private activate(): void {
    ChatTextSelection.dismiss();
    if (this.visible && this.foreground) {
      if (this.editConnection.requiresInteraction || this.connection.requiresInteraction || this.downloadState.busy && this.downloadState.connection.requiresInteraction) this.loadCredentials();
      this.handle?.controller.activate(this.kind);
    }
  }
  private foregroundChanged(): void {
    if (this.foreground && this.visible) this.handle?.controller.refresh(this.kind);
  }
  private refresh(): void { ChatTextSelection.dismiss(); this.handle?.controller.refresh(this.kind); }
  private navigateDirectory(path: string): void {
    ChatTextSelection.dismiss(); this.query = '';
    if (path === this.view.path && this.view.filePath) { this.handle?.controller.closeFile(); return; }
    this.fileScroller.scrollTo({ xOffset: 0, yOffset: 0 });
    this.handle?.controller.list(path);
  }
  private wide(): boolean { return this.widthValue >= 620; }
  private listWidth(detail: boolean): number { return this.wide() ? Math.max(190, Math.min(260, this.widthValue * 0.34)) : detail ? 0 : this.widthValue; }
  private detailWidth(detail: boolean): number { return this.wide() ? this.widthValue - this.listWidth(detail) : detail ? this.widthValue : 0; }
  private filteredEntries(): RemoteEntry[] {
    return this.view.entries.filter((entry: RemoteEntry) => (this.hidden || !entry.name.startsWith('.')) && entry.name.toLowerCase().includes(this.query.toLowerCase()));
  }
  private changeLabel(change: GitChange): string {
    const notes: string[] = [];
    if (change.status === 'U') notes.push('冲突');
    if (change.scope === 'untracked') notes.push('未跟踪');
    if (change.previousPath) notes.push('原 ' + displayPath(change.previousPath));
    if (change.binary) notes.push('二进制');
    else if (change.added !== undefined && change.removed !== undefined) notes.push('+' + change.added + ' −' + change.removed);
    return notes.join(' · ');
  }
  private time(timestamp: number): string { return new Date(timestamp * 1000).toLocaleString(); }
  @Builder private icon(name: string, label: string, id: string, action: () => void) {
    Button({ type: ButtonType.Normal }) { WorkbenchIcon({ name, iconSize: 17 }) }
      .id(id).width(44).height(44).padding(0).borderRadius(0).backgroundColor(Color.Transparent)
      .accessibilityText(label).onClick(action)
  }
  @Builder private note(message: string) {
    Text(message).fontSize(12).lineHeight(19).fontColor($r('app.color.text_secondary')).padding(12).width('100%')
  }
  @Builder private changesHeader() {
    Column() {
      Row({ space: 4 }) {
        if (this.view.change) this.icon('chevron-left', '返回文件列表', 'remote-back', () => this.handle?.controller.closeChange())
        Select([{ value: '本轮修改' }, { value: '全部未提交' }, { value: '未暂存' }, { value: '已暂存' }])
          .id('diff-scope-selector').selected(['current_turn', 'uncommitted', 'unstaged', 'staged'].indexOf(this.view.diffScope))
          .value(diffScopeLabel(this.view.diffScope)).font({ size: 12 }).fontColor($r('app.color.text_primary'))
          .backgroundColor(Color.Transparent).height(44).layoutWeight(1).accessibilityText('Diff 查看范围')
          .onSelect((index: number) => {
            const scopes: DiffScope[] = ['current_turn', 'uncommitted', 'unstaged', 'staged'];
            this.handle?.controller.selectDiffScope(scopes[index]);
          })
        if (this.view.changesLoading) LoadingProgress().width(18).height(18)
        else if (this.widthValue - this.topReserved >= 320) {
          Text(String(this.view.changes.length) + ' 个文件').fontSize(11).fontColor($r('app.color.text_muted')).maxLines(1)
        }
        this.icon('refresh', '刷新差异', 'remote-refresh', () => this.refresh())
      }.width('100%').constraintSize({ minHeight: 44 }).padding({ right: this.topReserved })
      if (this.view.change && !this.wide()) {
        Text(displayPath(this.view.change.path)).fontSize(12).fontColor($r('app.color.text_primary')).maxLines(2)
          .textOverflow({ overflow: TextOverflow.Ellipsis }).width('100%').padding({ left: 12, right: 12, bottom: 8 })
      }
    }.width('100%')
      .border({ width: { bottom: 0.5 }, color: $r('app.color.divider_color') })
  }
  private async localFileAction(action: string): Promise<void> {
    if (this.localBusy) return;
    if (action === 'export' && this.handle?.controller.hasFileEdits()) { this.localError = '请先保存或放弃草稿，再导出文件'; return; }
    this.localBusy = true; this.localError = '';
    try {
      const store = LocalFilesRuntime.store(), directory = this.directory + (this.view.path ? '/' + this.view.path : '');
      if (action === 'import') await store.importFiles(directory);
      else if (action === 'export') await store.exportFile(this.directory + '/' + this.view.filePath);
      else {
        const path = localChild(directory, this.localName);
        if (action === 'directory') await store.mkdir(path); else await store.write(path, '', 'missing');
        this.localAction = ''; this.localName = '';
      }
      await this.handle?.controller.list();
    } catch (error) { this.localError = (error as Error).message; }
    finally { this.localBusy = false; }
  }
  @Builder private localActions() {
    Column({ space: ComponentMetrics.spaceXs }) {
      Row() {
        FormAction({ label: '导入', actionId: 'workspace-import', available: !this.localBusy,
          onAction: (): void => { this.localFileAction('import'); } })
        this.icon('compose', '新建文件', 'workspace-new-file', (): void => { this.localAction = 'file'; this.localError = ''; })
        this.icon('folder-plus', '新建文件夹', 'workspace-new-directory', (): void => { this.localAction = 'directory'; this.localError = ''; })
      }.width('100%')
      if (this.localAction) {
        Text(this.localAction === 'directory' ? '文件夹名称' : '文件名称').fontSize(ComponentMetrics.typeCaption).width('100%')
          .fontColor($r('app.color.text_primary'))
        TextInput({ text: this.localName }).id('workspace-new-name').height(44).fontSize(ComponentMetrics.typeBody)
          .onChange((value: string): void => { this.localName = value; })
        Row() {
          FormAction({ label: '创建', primary: true, actionId: 'workspace-create', available: !this.localBusy,
            onAction: (): void => { this.localFileAction(this.localAction); } })
          FormAction({ label: '取消', available: !this.localBusy, onAction: (): void => { this.localAction = ''; this.localName = ''; } })
        }
      }
      if (this.localError) Text(this.localError).id('workspace-local-error').fontSize(ComponentMetrics.typeCaption)
        .fontColor($r('app.color.error_color')).width('100%')
    }.padding({ left: ComponentMetrics.spaceSm, right: ComponentMetrics.spaceSm }).width('100%')
  }
  @Builder private fileList() {
    Column() {
      if (!this.host) this.localActions()
      Row({ space: 2 }) {
        TextInput({ text: this.query, placeholder: '筛选当前目录' }).height(36).fontSize(12).layoutWeight(1)
          .backgroundColor($r('app.color.raised_background')).fontColor($r('app.color.text_primary')).borderRadius(6)
          .onChange((value: string) => { this.query = value; })
        Button(this.hidden ? '全部' : '常规', { type: ButtonType.Normal }).width(48).height(44).fontSize(11)
          .backgroundColor(Color.Transparent).fontColor($r('app.color.text_secondary')).accessibilityText(this.hidden ? '隐藏点文件' : '显示隐藏文件')
          .onClick(() => { this.hidden = !this.hidden; })
      }.width('100%').height(44).padding({ left: 6 })
      List({ scroller: this.fileScroller, space: 0 }) {
        if (this.view.directoryError || this.view.entries.length === 0) {
          ListItem() { RemoteReadState({ loading: this.view.directoryLoading, error: this.view.directoryError, empty: '此目录为空',
            onRetry: () => this.handle?.controller.list() }) }
        }
          ForEach(this.filteredEntries(), (entry: RemoteEntry) => {
            ListItem() {
              Button({ type: ButtonType.Normal }) {
                Row({ space: 8 }) {
                  WorkbenchIcon({ name: entry.kind === 'directory' ? 'folder' : entry.kind === 'link' ? 'link' : 'file', iconSize: 17 })
                  Text(displayPath(entry.name)).fontSize(12).fontColor($r('app.color.text_primary')).layoutWeight(1)
                    .maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
                  if (entry.kind === 'directory') WorkbenchIcon({ name: 'chevron-right', iconSize: 13 })
                }.width('100%')
              }.id('remote-entry-' + entry.path).width('100%').constraintSize({ minHeight: 44 }).padding({ left: 10, right: 8, top: 4, bottom: 4 })
                .borderRadius(0).backgroundColor(this.view.filePath === entry.path ? $r('app.color.selected_background') : Color.Transparent)
                .accessibilityText((entry.kind === 'directory' ? '目录 ' : '文件 ') + entry.name)
                .onClick(() => {
                  ChatTextSelection.dismiss();
                  if (entry.kind === 'directory') this.navigateDirectory(entry.path);
                  else this.handle?.controller.openFile(entry.path);
                })
            }
          }, (entry: RemoteEntry) => entry.path + ':' + entry.kind)
          if (this.filteredEntries().length === 0 && this.view.entries.length > 0) ListItem() { this.note('没有符合筛选条件的文件') }
          if (this.view.directoryMore) {
            ListItem() {
              Button(this.view.entries.length >= 10000 ? '条目过多，请进入子目录查看' : '加载更多文件', { type: ButtonType.Normal }).height(44).width('100%').fontSize(12)
                .backgroundColor(Color.Transparent).fontColor($r('app.color.text_secondary')).enabled(!this.view.directoryLoading && this.view.entries.length < 10000)
                .onClick(() => this.handle?.controller.list(this.view.path, true))
            }
          }
      }.width('100%').layoutWeight(1).scrollBar(BarState.Auto).scrollBarWidth(2).edgeEffect(EdgeEffect.None)
    }.width('100%').height('100%')
  }
  private startDownload(): void {
    if (!this.foreground || this.downloadState.busy || !this.view.rootPath || !this.view.filePath) return;
    ChatTextSelection.dismiss();
    if (!this.host) { this.localFileAction('export'); return; }
    this.handle?.download?.start(this.view.rootPath, this.view.filePath);
  }
  @Builder private downloadStatus() {
    if (this.downloadState.phase !== 'idle') {
      Row({ space: ComponentMetrics.spaceSm }) {
        Column({ space: ComponentMetrics.spaceXs }) {
          Text(displayPath(this.downloadState.name)).fontSize(ComponentMetrics.typeCaption).fontColor($r('app.color.text_primary'))
            .maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis }).width('100%')
          Text(this.downloadState.message).fontSize(ComponentMetrics.typeCaption)
            .fontColor(this.downloadState.phase === 'error' ? $r('app.color.error_color') : $r('app.color.text_secondary')).width('100%')
          if (this.downloadState.busy) {
            Text(downloadSize(this.downloadState.transferred) + ' / ' + downloadSize(this.downloadState.total))
              .fontSize(ComponentMetrics.typeCaption).fontColor($r('app.color.text_secondary')).width('100%')
          }
        }.layoutWeight(1).alignItems(HorizontalAlign.Start)
        if (this.host && this.downloadState.busy && this.downloadState.phase === 'receiving') {
          Button('取消', { type: ButtonType.Normal }).height(ComponentMetrics.touchSize).fontSize(ComponentMetrics.typeCaption)
            .fontColor($r('app.color.text_primary')).backgroundColor(Color.Transparent).accessibilityText('取消文件下载')
            .id('remote-download-cancel').onClick(() => this.handle?.download?.cancel())
        } else if (!this.downloadState.busy) {
          this.icon('close', '关闭下载提示', 'remote-download-dismiss', () => this.handle?.download?.clear())
        }
      }.width('100%').padding(ComponentMetrics.spaceSm)
        .border({ width: { bottom: 0.5 }, color: $r('app.color.divider_color') })
    }
  }
  private showSaveLimits(): void {
    this.getUIContext().showAlertDialog({
      title: '保存限制',
      message: '远端编辑器用「临时文件 + 整体替换」保存，避免断网或失败写坏原文件：\n\n' +
        '· 内容、权限位和属主保留；ACL 与扩展属性（如 macOS 下载来源标记）不保留。\n' +
        '· 文件存在多个硬链接时，其他名字仍指向旧内容。\n' +
        '· 含特殊权限位（setuid/setgid/sticky）或服务器上报扩展属性的文件会被拒绝编辑。\n' +
        '· 保存前会核对远端改动；发现冲突时可选择覆盖、比较或放弃草稿。',
      primaryButton: { value: '知道了', action: (): void => {} }
    });
  }
  private requestSave(): void {
    const edit = this.view.edit;
    if (!this.foreground || edit.loading || edit.saving || edit.blocked || edit.conflict || !edit.revision || edit.text === edit.original) return;
    if (edit.standardSaveAccepted) { this.handle?.controller.saveEditing(); return; }
    this.getUIContext().showAlertDialog({
      title: '按普通文件方式保存？',
      message: '为防止保存失败或断网写坏原文件，App 会先写临时文件再整体替换。\n\n' +
        '· 内容、权限和属主保留；ACL、扩展属性不保留，硬链接不会同步。\n' +
        '· 确认后不再重复询问，可随时在 ⋯ 菜单查看保存限制。',
      primaryButton: { value: '确认并保存', action: (): void => { this.handle?.controller.confirmStandardSave(edit.identity); this.handle?.controller.saveEditing(); } },
      secondaryButton: { value: '取消', action: (): void => {} }
    });
  }
  private openCompare(): void {
    const edit = this.view.edit;
    if (!edit.conflict) return;
    this.compareLines = lineDiff(edit.remoteText, edit.text);
    this.compareOpen = true;
  }
  @Builder private compareSheet() {
    Column({ space: ComponentMetrics.spaceSm }) {
      Row({ space: ComponentMetrics.spaceSm }) {
        Text('文件 ↔ 草稿').fontSize(ComponentMetrics.typeBody).fontColor($r('app.color.text_primary')).layoutWeight(1)
        this.icon('close', '关闭差异比较', 'remote-compare-close', () => { this.compareOpen = false; })
      }.width('100%').constraintSize({ minHeight: ComponentMetrics.touchSize })
      RemoteDiffPreview({ lines: this.compareLines, identity: 'remote-editor-compare' }).layoutWeight(1)
    }.width('100%').height('100%').padding(ComponentMetrics.spaceSm)
  }
  @Builder private editorMenu() {
    Menu() {
      MenuItem({ content: '核对文件' }).enabled(this.foreground && !this.view.edit.loading && !this.view.edit.saving && !this.view.edit.blocked)
        .id('remote-editor-check').onClick(() => this.handle?.controller.checkEditedFile())
      MenuItem({ content: '重新读取' }).enabled(this.foreground && !this.view.edit.saving)
        .id('remote-editor-reload').onClick(() => this.handle?.controller.reloadEditor())
      MenuItem({ content: '查看保存限制' }).enabled(!this.view.edit.saving)
        .id('remote-editor-limits-menu').onClick(() => this.showSaveLimits())
    }
  }
  @Builder private textEditor() {
    Column({ space: ComponentMetrics.spaceXs }) {
      if (this.view.edit.loading || this.view.edit.saving) {
        Row({ space: ComponentMetrics.spaceSm }) {
          LoadingProgress().width(ComponentMetrics.iconInline).height(ComponentMetrics.iconInline)
          Text(this.view.edit.loading ? '正在读取完整文本' : '正在保存或核对文件').fontSize(ComponentMetrics.typeCaption)
            .fontColor($r('app.color.text_secondary'))
        }.width('100%')
      }
      if (this.view.edit.error) {
        Text(this.view.edit.error).fontSize(ComponentMetrics.typeCaption).fontColor($r('app.color.error_color')).width('100%')
      } else if (this.view.edit.message) {
        Text(this.view.edit.message).fontSize(ComponentMetrics.typeCaption)
          .fontColor(this.view.edit.text === this.view.edit.original ? $r('app.color.success_color') : $r('app.color.text_secondary')).width('100%')
      }
      if (this.view.edit.discardPending) {
        Column({ space: ComponentMetrics.spaceXs }) {
          Text('此文件有未保存改动，放弃后无法恢复。').fontSize(ComponentMetrics.typeBody).fontColor($r('app.color.text_primary')).width('100%')
          Row({ space: ComponentMetrics.spaceSm }) {
            Button('继续编辑', { type: ButtonType.Normal }).height(ComponentMetrics.touchSize).layoutWeight(1)
              .fontSize(ComponentMetrics.typeBody).fontColor($r('app.color.text_primary')).backgroundColor($r('app.color.raised_background'))
              .id('remote-editor-keep').onClick(() => this.handle?.controller.keepEditing())
            Button('放弃并继续', { type: ButtonType.Normal }).height(ComponentMetrics.touchSize).layoutWeight(1)
              .fontSize(ComponentMetrics.typeBody).fontColor($r('app.color.error_color')).backgroundColor($r('app.color.raised_background'))
              .id('remote-editor-discard').onClick(() => this.handle?.controller.discardAndContinue())
          }.width('100%')
        }.width('100%').padding({ top: ComponentMetrics.spaceSm, bottom: ComponentMetrics.spaceSm })
      }
      if (this.view.edit.conflict) {
        Column({ space: ComponentMetrics.spaceXs }) {
          Text('文件内容已变化，草稿仍保留。请选择处理方式。').fontSize(ComponentMetrics.typeBody)
            .fontColor($r('app.color.error_color')).width('100%')
          Row({ space: ComponentMetrics.spaceSm }) {
            Button('覆盖文件', { type: ButtonType.Normal }).height(ComponentMetrics.touchSize).layoutWeight(1)
              .fontSize(ComponentMetrics.typeBody).fontColor($r('app.color.error_color')).backgroundColor($r('app.color.raised_background'))
              .enabled(!this.view.edit.saving).id('remote-editor-overwrite').onClick(() => this.handle?.controller.overwriteRemote())
            Button('比较', { type: ButtonType.Normal }).height(ComponentMetrics.touchSize).layoutWeight(1)
              .fontSize(ComponentMetrics.typeBody).fontColor($r('app.color.text_primary')).backgroundColor($r('app.color.raised_background'))
              .enabled(!this.view.edit.saving).id('remote-editor-compare').onClick(() => this.openCompare())
            Button('放弃草稿', { type: ButtonType.Normal }).height(ComponentMetrics.touchSize).layoutWeight(1)
              .fontSize(ComponentMetrics.typeBody).fontColor($r('app.color.text_primary')).backgroundColor($r('app.color.raised_background'))
              .enabled(!this.view.edit.saving).id('remote-editor-discard-conflict').onClick(() => this.handle?.controller.discardConflict())
          }.width('100%')
        }.width('100%').padding({ top: ComponentMetrics.spaceXs, bottom: ComponentMetrics.spaceXs })
      } else if (this.host && !this.view.edit.standardSaveAccepted && !this.view.edit.blocked && !!this.view.edit.revision) {
        Row({ space: ComponentMetrics.spaceSm }) {
          Text('以普通文件方式保存').fontSize(ComponentMetrics.typeCaption).fontColor($r('app.color.text_secondary')).layoutWeight(1)
          Button('查看限制', { type: ButtonType.Normal }).height(ComponentMetrics.touchSize).fontSize(ComponentMetrics.typeCaption)
            .backgroundColor(Color.Transparent).fontColor($r('app.color.accent_color'))
            .id('remote-editor-limits').accessibilityText('查看保存限制详情').onClick(() => this.showSaveLimits())
        }.width('100%').constraintSize({ minHeight: ComponentMetrics.touchSize })
      }
      ForEach([this.view.edit.identity], (identity: number) => {
        TextArea({ text: this.view.edit.text, placeholder: '文件内容' }).id('remote-file-editor').width('100%').layoutWeight(1)
          .fontFamily('monospace').fontSize(ComponentMetrics.typeBody).fontColor($r('app.color.text_primary'))
          .backgroundColor($r('app.color.app_background')).borderRadius(ComponentMetrics.controlRadius)
          .padding(ComponentMetrics.spaceSm).maxLength(this.host ? 65536 : 262144).copyOption(CopyOptions.LocalDevice)
          .enabled(!this.view.edit.loading && !!this.view.edit.revision).accessibilityText('编辑文件内容')
          .onChange((text: string) => this.handle?.controller.updateFileDraft(text, identity))
      }, (identity: number) => String(identity))
      Text((this.view.edit.text !== this.view.edit.original ? '未保存 · ' : '') + '草稿仅保留本次运行；退出前请保存。')
        .fontSize(ComponentMetrics.typeCaption).fontColor($r('app.color.text_secondary')).width('100%')
    }.width('100%').height('100%').padding(ComponentMetrics.spaceSm)
      .bindSheet(this.compareOpen, this.compareSheet, { height: SheetSize.LARGE, showClose: false, dragBar: true,
        enableOutsideInteractive: false, onWillDismiss: (action: DismissSheetAction) => { this.compareOpen = false; action.dismiss(); } })
  }
  @Builder private filePreview() {
    Column() {
      if (this.view.filePath) {
        Row() {
          Text(this.view.edit.open ? '文件内容 · UTF-8' : this.wide() ? displayPath((this.view.rootPath === '/' ? '' : this.view.rootPath) + '/' + this.view.filePath) : '完整文件')
            .fontSize(ComponentMetrics.typeCaption).fontColor($r('app.color.text_secondary')).maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1)
          if (this.view.edit.open) {
            Button('完成', { type: ButtonType.Normal }).height(ComponentMetrics.touchSize).fontSize(ComponentMetrics.typeCaption)
              .backgroundColor(Color.Transparent).fontColor($r('app.color.text_primary')).enabled(!this.view.edit.saving)
              .id('remote-editor-finish').onClick(() => this.handle?.controller.finishEditing())
            FormAction({ label: '保存', primary: true, actionId: 'remote-editor-save',
              available: this.foreground && !this.view.edit.loading && !this.view.edit.saving && !!this.view.edit.revision && !this.view.edit.blocked && !this.view.edit.conflict && this.view.edit.text !== this.view.edit.original,
              onAction: () => { this.requestSave(); } })
            Button({ type: ButtonType.Normal }) { WorkbenchIcon({ name: 'more', iconSize: ComponentMetrics.iconAction }) }
              .width(ComponentMetrics.touchSize).height(ComponentMetrics.touchSize).padding(0).backgroundColor(Color.Transparent)
              .accessibilityText('文件编辑更多操作').bindMenu(this.editorMenu)
          } else {
            Button('编辑', { type: ButtonType.Normal }).height(ComponentMetrics.touchSize).fontSize(ComponentMetrics.typeCaption)
              .backgroundColor(Color.Transparent).fontColor($r('app.color.text_primary'))
              .enabled(this.foreground && !this.view.fileLoading && !!this.view.file && !this.view.file.binary && (this.host ? !this.view.file.truncated : this.view.file.size <= 262144))
              .id('remote-edit-file').onClick(() => this.handle?.controller.beginEditing())
          Button({ type: ButtonType.Normal }) {
            Row({ space: ComponentMetrics.spaceXs }) {
              WorkbenchIcon({ name: 'download', iconSize: ComponentMetrics.iconInline })
              Text(this.host ? '下载' : '导出').fontSize(ComponentMetrics.typeCaption).fontColor($r('app.color.text_primary'))
            }
          }.height(ComponentMetrics.touchSize).padding({ left: ComponentMetrics.spaceSm, right: ComponentMetrics.spaceSm })
            .backgroundColor(Color.Transparent).enabled(this.foreground && !this.downloadState.busy && !!this.view.rootPath)
            .accessibilityText(this.host ? '下载完整文件到手机' : '导出完整文件').id('remote-download-file').onClick(() => this.startDownload())
          }
          if (this.wide()) this.icon('close', '关闭文件预览', 'remote-close-file', () => this.handle?.controller.closeFile())
        }.width('100%').constraintSize({ minHeight: ComponentMetrics.touchSize }).padding({ left: ComponentMetrics.spaceSm })
        if (!this.host && this.localError && !this.wide()) this.note(this.localError)
        if (this.view.edit.open) { Column() { this.textEditor() }.layoutWeight(1).width('100%') }
        else if (this.view.fileLoading || this.view.fileError) RemoteReadState({ loading: this.view.fileLoading, error: this.view.fileError,
          onRetry: () => this.handle?.controller.openFile(this.view.filePath) })
        else if (this.view.file) {
          if (this.view.edit.error) this.note(this.view.edit.error)
          if (this.view.file.binary) this.note('二进制文件，无法作为文本预览 · ' + this.view.file.size + ' 字节')
          else if (this.view.file.text.length === 0) this.note('空文件')
          else {
            if (this.view.file.truncated) this.note('大文件：仅预览前 64 KiB / 4,000 行，完整文件保留在工作区')
            RemoteCodeView({ text: this.view.file.text, language: fileLanguage(this.view.filePath), identity: this.view.filePath }).layoutWeight(1)
          }
        }
      } else this.note('选择文件查看内容')
    }.width('100%').height('100%')
  }
  @Builder private files() {
    Column() {
      Row() {
        if (this.view.path || this.view.filePath && !this.wide()) {
          this.icon('chevron-left', this.view.filePath && !this.wide() ? '返回文件列表' : '返回上级目录', 'remote-back', () => {
            this.query = '';
            if (this.wide()) this.navigateDirectory(parentPath(this.view.path));
            else this.handle?.controller.up();
          })
        }
        WorkspaceBreadcrumbs({ directory: this.view.rootPath || (this.directory.startsWith('/') ? this.directory : '工作目录'), path: this.view.path,
          filePath: !this.wide() ? this.view.filePath : '',
          onNavigate: (path: string) => this.navigateDirectory(path) }).layoutWeight(1)
        if (this.view.directoryLoading) LoadingProgress().width(18).height(18).margin({ right: 5 })
        this.icon('refresh', '刷新当前工具', 'remote-refresh', () => this.refresh())
      }.id('remote-file-path-bar').width('100%').height(44).padding({ right: this.topReserved })
        .border({ width: { bottom: 0.5 }, color: $r('app.color.divider_color') })
      Row() {
        Column() { this.fileList() }.width(this.listWidth(!!this.view.filePath)).height('100%')
          .visibility(this.wide() || !this.view.filePath ? Visibility.Visible : Visibility.None).clip(true)
        Column() { this.filePreview() }.width(this.detailWidth(!!this.view.filePath)).height('100%')
          .visibility(this.wide() || !!this.view.filePath ? Visibility.Visible : Visibility.None)
          .border({ width: { left: this.wide() ? 0.5 : 0 }, color: $r('app.color.divider_color') }).clip(true)
      }.width('100%').layoutWeight(1)
    }.width('100%').height('100%')
  }
  @Builder private changeRow(change: GitChange, selected: boolean, open: () => void) {
    Button({ type: ButtonType.Normal }) {
      Row({ space: 8 }) {
        Text(change.status).fontSize(12).fontFamily('monospace').width(16)
          .fontColor(change.status === 'D' || change.status === 'U' ? $r('app.color.error_color') : $r('app.color.syntax_string'))
        Column({ space: 2 }) {
          Text(displayPath(change.path)).fontSize(12).fontColor($r('app.color.text_primary')).width('100%').maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
          if (this.changeLabel(change)) Text(this.changeLabel(change)).fontSize(10).fontColor($r('app.color.text_muted')).width('100%').maxLines(1)
        }.layoutWeight(1).alignItems(HorizontalAlign.Start)
      }.width('100%')
    }.id('remote-change-' + change.id).width('100%').constraintSize({ minHeight: 48 }).padding({ left: 10, right: 8, top: 6, bottom: 6 })
      .borderRadius(0).backgroundColor(selected ? $r('app.color.selected_background') : Color.Transparent).onClick(open)
  }
  @Builder private changes() {
    Column() {
      this.changesHeader()
      Row() {
        Column() {
          List({ scroller: this.changesScroller }) {
            if (this.view.repository) ListItem() {
              Text('仓库 · ' + displayPath(this.view.repository)).fontSize(10).fontColor($r('app.color.text_muted'))
                .maxLines(2).padding({ left: 10, right: 8, top: 6, bottom: 6 }).width('100%')
            }
            if (this.view.changesError || this.view.changes.length === 0) {
              ListItem() { RemoteReadState({ loading: this.view.changesLoading, error: this.view.changesError, empty: '此范围内没有改动',
                onRetry: () => this.handle?.controller.status() }) }
            }
              ForEach(this.view.changes, (change: GitChange) => {
                ListItem() { this.changeRow(change, change.id === this.view.change?.id, () => this.handle?.controller.openChange(change)) }
              }, (change: GitChange) => change.id + ':' + change.status + ':' + change.previousPath)
          }.width('100%').height('100%').scrollBar(BarState.Auto).scrollBarWidth(2)
        }.width(this.listWidth(!!this.view.change)).height('100%').visibility(this.wide() || !this.view.change ? Visibility.Visible : Visibility.None).clip(true)
        Column() {
          if (this.view.change) {
            if (this.wide()) this.note(displayPath(this.view.change.path) + (this.changeLabel(this.view.change) ? ' · ' + this.changeLabel(this.view.change) : ''))
            RemoteDiffPreview({ lines: this.view.diff, loading: this.view.diffLoading, error: this.view.diffError, identity: this.view.change.id,
              empty: this.view.change.status ? '没有可显示的文本差异' : '此文件在所选范围内没有改动',
              onRetry: () => { if (this.view.changesError) this.handle?.controller.status(); else if (this.view.change) this.handle?.controller.openChange(this.view.change); } }).layoutWeight(1)
          } else this.note('选择改动文件查看 Diff')
        }.width(this.detailWidth(!!this.view.change)).height('100%').visibility(this.wide() || !!this.view.change ? Visibility.Visible : Visibility.None)
          .border({ width: { left: this.wide() ? 0.5 : 0 }, color: $r('app.color.divider_color') }).clip(true)
      }.width('100%').layoutWeight(1)
    }.width('100%').height('100%')
  }
  @Builder private historyList() {
    GitHistoryList({ graph: this.view.graph, selectedHash: this.view.commit?.hash ?? '', ref: this.view.ref, refs: this.view.refs,
      loading: this.view.historyLoading, error: this.view.historyError, more: this.view.historyMore,
      availableWidth: gitHistoryListWidth(this.widthValue), onSelect: (commit: GitCommit) => this.handle?.controller.openCommit(commit),
      onFilter: (ref: string) => this.handle?.controller.history(false, ref), onMore: () => this.handle?.controller.history(true),
      onRetry: () => this.handle?.controller.retryHistory() })
  }
  @Builder private commitDetail() {
    Column() {
      if (!this.view.commit) this.note('选择提交查看详情和文件改动')
      else if (this.view.commitChange) {
        Row() {
          Text(displayPath(this.view.commitChange.path)).fontSize(11).fontColor($r('app.color.text_secondary')).maxLines(1).layoutWeight(1)
        }.height(36).width('100%').padding({ left: 10, right: 10 })
        RemoteDiffPreview({ lines: this.view.commitDiff, loading: this.view.commitDiffLoading, error: this.view.commitDiffError,
          identity: this.view.commit.hash + this.view.commitChange.id,
          onRetry: () => { if (this.view.commitChange) this.handle?.controller.openCommitDiff(this.view.commitChange); } }).layoutWeight(1)
      } else {
        List() {
          ListItem() {
            Column({ space: 5 }) {
              Text(this.view.commit.subject).fontSize(14).fontColor($r('app.color.text_primary')).width('100%')
              Text(this.view.commit.author + ' · ' + this.time(this.view.commit.timestamp)).fontSize(11).fontColor($r('app.color.text_secondary')).width('100%')
              Text(this.view.commit.hash).fontSize(10).fontFamily('monospace').fontColor($r('app.color.text_muted')).width('100%').wordBreak(WordBreak.BREAK_ALL)
              if (this.view.commit.refs) Text(this.view.commit.refs).fontSize(11).fontColor($r('app.color.syntax_property')).width('100%')
              if (this.view.commit.parents.length > 1) Text('合并提交 · 改动相对于第一个父提交').fontSize(11).fontColor($r('app.color.text_muted')).width('100%')
            }.padding(10).width('100%')
          }
          if (this.view.commitLoading || this.view.commitError || this.view.commitFiles.length === 0) {
            ListItem() { RemoteReadState({ loading: this.view.commitLoading, error: this.view.commitError, empty: '此提交没有文件改动',
              onRetry: () => { if (this.view.commit) this.handle?.controller.openCommit(this.view.commit); } }) }
          }
          ForEach(this.view.commitFiles, (change: GitChange) => {
            ListItem() { this.changeRow(change, false, () => this.handle?.controller.openCommitDiff(change)) }
          }, (change: GitChange) => change.id)
        }.width('100%').layoutWeight(1).scrollBar(BarState.Auto).scrollBarWidth(2)
      }
    }.width('100%').height('100%')
  }
  @Builder private history() {
    Column() {
      Row() {
        if (this.view.commit) this.icon('chevron-left', this.view.commitChange ? '返回提交详情' : '返回提交历史', 'remote-back', () => {
          if (this.view.commitChange) this.handle?.controller.closeCommitDiff();
          else this.handle?.controller.closeCommit();
        })
        Text(this.view.commit && !this.wide() ? this.view.commitChange ? '文件改动' : '提交详情' : '提交历史')
          .fontSize(12).fontColor($r('app.color.text_primary')).layoutWeight(1).padding({ left: this.view.commit ? 0 : 10 })
        if (this.view.historyLoading) LoadingProgress().width(18).height(18).margin({ right: 5 })
        this.icon('refresh', '刷新提交历史', 'remote-refresh', () => this.refresh())
      }.width('100%').height(44).padding({ right: this.topReserved })
        .border({ width: { bottom: 0.5 }, color: $r('app.color.divider_color') })
      Stack({ alignContent: Alignment.TopStart }) {
        Column() { this.historyList() }.width(gitHistoryListWidth(this.widthValue)).height('100%')
          .visibility(this.wide() || !this.view.commit ? Visibility.Visible : Visibility.Hidden).clip(true)
        Column() { this.commitDetail() }.width(this.wide() ? this.widthValue - gitHistoryListWidth(this.widthValue) : this.widthValue).height('100%')
          .position({ x: this.wide() ? gitHistoryListWidth(this.widthValue) : 0, y: 0 })
          .visibility(this.wide() || !!this.view.commit ? Visibility.Visible : Visibility.Hidden)
          .border({ width: { left: this.wide() ? 0.5 : 0 }, color: $r('app.color.divider_color') }).clip(true)
      }.width('100%').layoutWeight(1)
    }.width('100%').height('100%')
  }
  build() {
    Stack() {
      if (this.attachError) this.note(this.attachError)
      else if (this.host && this.editConnection.requiresInteraction) {
        SshConnectionPane({ host: this.host, state: this.editConnection, credentials: this.credentials,
          selectedCredentialId: this.editConnection.credentialId || '', credentialBusy: this.editConnection.credentialBusy || false,
          authActionLabel: '认证并编辑文件', onConnect: () => {}, onCancel: () => this.handle?.editor.cancel(),
          onTrust: () => { this.handle?.editor.trust?.(); },
          onAuthenticate: (kind: string, secret: string, passphrase: string) => this.handle?.editor.authenticate?.(kind, secret, passphrase),
          onSelectCredential: (credential: CredentialInfo) => this.handle?.editor.selectCredential?.(credential.id, credential.kind),
          onUseSaved: () => { this.handle?.editor.useSaved?.(); }, onManageCredentials: this.onManageCredentials })
      }
      else if (this.host && this.downloadState.busy && this.downloadState.phase === 'receiving' && this.downloadState.connection.requiresInteraction) {
        SshConnectionPane({ host: this.host, state: this.downloadState.connection, credentials: this.credentials,
          selectedCredentialId: this.downloadState.connection.credentialId || '', credentialBusy: this.downloadState.connection.credentialBusy || false,
          authActionLabel: '认证并下载文件', onConnect: () => {}, onCancel: () => this.handle?.download?.cancel(),
          onTrust: () => { this.handle?.download?.trust(); },
          onAuthenticate: (kind: string, secret: string, passphrase: string) => this.handle?.download?.authenticate(kind, secret, passphrase),
          onSelectCredential: (credential: CredentialInfo) => this.handle?.download?.selectCredential(credential.id, credential.kind),
          onUseSaved: () => { this.handle?.download?.useSaved(); }, onManageCredentials: this.onManageCredentials })
      }
      else if (this.host && this.connection.requiresInteraction) {
        SshConnectionPane({ host: this.host, state: this.connection, credentials: this.credentials,
          selectedCredentialId: this.connection.credentialId || '', credentialBusy: this.connection.credentialBusy || false,
          authActionLabel: '认证并读取工作区', onConnect: () => this.refresh(), onCancel: () => this.handle?.connection.close(),
          onTrust: () => { this.handle?.connection.trust?.(); },
          onAuthenticate: (kind: string, secret: string, passphrase: string) => this.handle?.connection.authenticate?.(kind, secret, passphrase),
          onSelectCredential: (credential: CredentialInfo) => this.handle?.connection.selectCredential?.(credential.id, credential.kind),
          onUseSaved: () => { this.handle?.connection.useSaved?.(); }, onManageCredentials: this.onManageCredentials })
      } else {
        Column() { this.downloadStatus(); Column() { this.files() }.layoutWeight(1).width('100%') }.width('100%').height('100%').visibility(this.kind === 'tree' ? Visibility.Visible : Visibility.Hidden)
        Column() { this.changes() }.width('100%').height('100%').visibility(this.kind === 'diff' ? Visibility.Visible : Visibility.Hidden)
        Column() { this.history() }.width('100%').height('100%').visibility(this.kind === 'git' ? Visibility.Visible : Visibility.Hidden)
      }
    }.width('100%').height('100%').backgroundColor($r('app.color.panel_background'))
      .onSizeChange((_old: SizeOptions, size: SizeOptions) => { const width = Number(size.width); if (width > 0) this.widthValue = width; })
  }
}
