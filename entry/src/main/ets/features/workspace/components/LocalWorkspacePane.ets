import { LocalWorkspaceRuntime } from '../service/LocalWorkspaceRuntime';
import { LocalWorkspaceView } from '../service/LocalWorkspaceController';
import { LocalFileEntry, LOCAL_WORKSPACE_ROOT, localParent, localTextPreview } from '../../../core/files/LocalWorkspaceModels';
import { ComponentMetrics } from '../../../shared/model/ComponentMetrics';
import { WorkbenchIcon } from '../../../shared/components/WorkbenchIcon';
import { FormAction } from '../../../shared/components/FormAction';
import { RemoteCodeView } from './RemoteCodeView';
import { fileLanguage } from '../model/RemoteWorkspaceModels';

@Component
export struct LocalWorkspacePane {
  @State private view: LocalWorkspaceView = { directory: LOCAL_WORKSPACE_ROOT, entries: [], busy: false, error: '', notice: '', query: '', creation: '', name: '' };
  @State private paneWidth: number = 0;
  private fontSize: number = ComponentMetrics.typeBody;
  @Prop fullscreen: boolean = false;
  onReturnChat: () => void = (): void => {};
  onMaximize: () => void = (): void => {};
  private unsubscribe?: () => void;
  private scroller: Scroller = new Scroller();
  aboutToAppear(): void {
    this.unsubscribe = LocalWorkspaceRuntime.controller().subscribe((view: LocalWorkspaceView): void => { this.view = view; });
    LocalWorkspaceRuntime.controller().refresh();
  }
  aboutToDisappear(): void { this.unsubscribe?.(); }
  private wide(): boolean { return this.paneWidth >= 640; }
  private entries(): LocalFileEntry[] { return this.view.entries.filter((entry: LocalFileEntry): boolean => entry.name.toLowerCase().includes(this.view.query.toLowerCase())); }
  private confirmReload(): void {
    if (!LocalWorkspaceRuntime.controller().dirty()) { LocalWorkspaceRuntime.controller().reload(); return; }
    this.getUIContext().showAlertDialog({ title: '放弃此文件的未保存修改？', message: '将重新读取已保存的文件。',
      primaryButton: { value: '保留修改', action: (): void => {} },
      secondaryButton: { value: '重新读取', action: (): void => { LocalWorkspaceRuntime.controller().reload(); } } });
  }
  @Builder private icon(name: string, label: string, id: string, action: () => void) {
    Button({ type: ButtonType.Normal }) { WorkbenchIcon({ name, iconSize: ComponentMetrics.iconAction }) }
      .id(id).width(ComponentMetrics.touchSize).height(ComponentMetrics.touchSize).padding(0)
      .backgroundColor(Color.Transparent).borderRadius(ComponentMetrics.controlRadius).accessibilityText(label).onClick(action)
  }
  @Builder private files() {
    Column({ space: ComponentMetrics.spaceSm }) {
      Row() {
        this.icon('chevron-left', '上一级目录', 'local-files-up', (): void => { LocalWorkspaceRuntime.controller().navigate(localParent(this.view.directory)); })
        Text(this.view.directory === LOCAL_WORKSPACE_ROOT ? '工作区' : this.view.directory.slice(LOCAL_WORKSPACE_ROOT.length + 1))
          .fontSize(this.fontSize).fontColor($r('app.color.text_primary')).maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1)
        this.icon('refresh', '刷新文件列表', 'local-files-refresh', (): void => { LocalWorkspaceRuntime.controller().refresh(); })
      }.width('100%')
      Text('筛选当前目录').fontSize(ComponentMetrics.typeCaption).fontColor($r('app.color.text_secondary')).width('100%')
      TextInput({ text: this.view.query, placeholder: '输入文件名' }).id('local-files-filter').height(44)
        .fontSize(this.fontSize).accessibilityText('筛选当前目录').onChange((value: string): void => LocalWorkspaceRuntime.controller().query(value))
      Row({ space: ComponentMetrics.spaceSm }) {
        FormAction({ label: '导入', icon: 'upload', actionId: 'local-files-import', available: !this.view.busy, onAction: (): void => { LocalWorkspaceRuntime.controller().importFiles(); } })
        this.icon('compose', '新建文件', 'local-files-new', (): void => LocalWorkspaceRuntime.controller().startCreation('file'))
        this.icon('folder-plus', '新建文件夹', 'local-files-mkdir', (): void => LocalWorkspaceRuntime.controller().startCreation('directory'))
      }.width('100%')
      List({ scroller: this.scroller, space: 2 }) {
        ForEach(this.entries(), (entry: LocalFileEntry) => {
          ListItem() {
            Button({ type: ButtonType.Normal }) {
              Row({ space: ComponentMetrics.spaceSm }) {
                WorkbenchIcon({ name: entry.directory ? 'folder' : 'file', iconSize: 18 })
                Text(entry.name).fontSize(this.fontSize).fontColor($r('app.color.text_primary')).maxLines(2)
                  .textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1)
                if (entry.directory) WorkbenchIcon({ name: 'chevron-right', iconSize: 14 })
              }.width('100%')
            }.id('local-file-' + entry.path).constraintSize({ minHeight: ComponentMetrics.rowMinHeight }).width('100%').padding(ComponentMetrics.spaceSm)
              .backgroundColor(this.view.selected?.path === entry.path ? $r('app.color.selected_background') : Color.Transparent)
              .borderRadius(ComponentMetrics.controlRadius).enabled(!this.view.busy).accessibilityText((entry.directory ? '文件夹 ' : '文件 ') + entry.name)
              .onClick((): void => { LocalWorkspaceRuntime.controller().open(entry); })
          }
        }, (entry: LocalFileEntry): string => entry.path)
        if (this.view.nextOffset !== undefined) ListItem() {
          FormAction({ label: '加载更多', available: !this.view.busy, onAction: (): void => { LocalWorkspaceRuntime.controller().more(); } })
        }
        if (!this.view.entries.length && !this.view.busy) ListItem() {
          Text('导入文件，或让助手在这里创建文件。').fontSize(this.fontSize).fontColor($r('app.color.text_secondary')).padding(ComponentMetrics.spaceLg)
        }
      }.layoutWeight(1).width('100%').onDidScroll((): void => { LocalWorkspaceRuntime.controller().listScroll = this.scroller.currentOffset().yOffset; })
        .onAppear((): void => { this.scroller.scrollTo({ xOffset: 0, yOffset: LocalWorkspaceRuntime.controller().listScroll }); })
    }.padding(ComponentMetrics.spaceSm).height('100%')
  }
  @Builder private detail() {
    Column({ space: ComponentMetrics.spaceSm }) {
      if (this.view.selected) {
        Row() {
          this.icon('chevron-left', '返回文件列表', 'local-file-back', (): void => { LocalWorkspaceRuntime.controller().back(); })
          Text(this.view.selected.path.slice(this.view.selected.path.lastIndexOf('/') + 1))
            .fontSize(this.fontSize).fontColor($r('app.color.text_primary')).maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1)
          if (this.view.selected.draft !== this.view.selected.content) Text('未保存')
            .fontSize(ComponentMetrics.typeCaption).fontColor($r('app.color.text_secondary'))
        }.width('100%')
        Row({ space: ComponentMetrics.spaceSm }) {
          if (this.view.selected.revision) FormAction({ label: this.view.selected.editing ? '保存' : '编辑', primary: this.view.selected.editing,
            actionId: 'local-file-edit-save', available: !this.view.busy, onAction: (): void => {
              if (this.view.selected?.editing) LocalWorkspaceRuntime.controller().save(); else LocalWorkspaceRuntime.controller().edit();
            } })
          FormAction({ label: '导出', actionId: 'local-file-export', available: !this.view.busy && this.view.selected.draft === this.view.selected.content,
            onAction: (): void => { LocalWorkspaceRuntime.controller().exportFile(); } })
          this.icon('refresh', '重新读取文件', 'local-file-reload', (): void => this.confirmReload())
        }.width('100%')
        if (this.view.selected.error) Text(this.view.selected.error).fontSize(this.fontSize).fontColor($r('app.color.text_secondary')).width('100%')
        else if (this.view.selected.editing) {
          Text('文件内容').fontSize(ComponentMetrics.typeCaption).fontColor($r('app.color.text_secondary')).width('100%')
          TextArea({ text: this.view.selected.draft }).id('local-file-editor').fontSize(this.fontSize).fontFamily('monospace')
            .fontColor($r('app.color.text_primary')).backgroundColor($r('app.color.component_inset')).width('100%').layoutWeight(1)
            .enabled(!this.view.busy).onChange((value: string): void => LocalWorkspaceRuntime.controller().draft(value))
        } else {
          if (localTextPreview(this.view.selected.content).truncated) Text('预览已截取，编辑和导出包含完整文件')
            .fontSize(ComponentMetrics.typeCaption).fontColor($r('app.color.text_secondary')).width('100%')
          RemoteCodeView({ text: localTextPreview(this.view.selected.content).text, language: fileLanguage(this.view.selected.path), identity: this.view.selected.path })
            .width('100%').layoutWeight(1)
        }
      } else {
        Blank().layoutWeight(1)
        Text('选择文件查看或编辑').fontSize(this.fontSize).fontColor($r('app.color.text_secondary'))
        Blank().layoutWeight(1)
      }
    }.height('100%').width('100%').padding(ComponentMetrics.spaceSm)
  }
  build() {
    Column() {
      Row() {
        Text('手机文件').fontSize(ComponentMetrics.typeLabel).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary')).layoutWeight(1)
        this.icon(this.fullscreen ? 'collapse' : 'expand', this.fullscreen ? '恢复分栏' : '展开文件区', 'local-files-maximize', this.onMaximize)
        this.icon('close', '返回会话', 'local-files-close', this.onReturnChat)
      }.width('100%').padding({ left: ComponentMetrics.spaceLg, right: ComponentMetrics.spaceXs })
      if (this.view.busy) Progress({ value: 0, type: ProgressType.Linear }).width('100%').height(2)
      if (this.view.error || this.view.notice) Text(this.view.error || this.view.notice).id('local-files-status').fontSize(this.fontSize)
        .fontColor(this.view.error ? $r('app.color.error_color') : $r('app.color.text_secondary')).width('100%').padding(ComponentMetrics.spaceSm)
      if (this.view.creation) Column({ space: ComponentMetrics.spaceSm }) {
        Text(this.view.creation === 'directory' ? '文件夹名称' : '文件名称').fontSize(this.fontSize).fontColor($r('app.color.text_primary')).width('100%')
        TextInput({ text: this.view.name }).id('local-files-name').height(44).fontSize(this.fontSize)
          .onChange((value: string): void => LocalWorkspaceRuntime.controller().name(value))
        Row({ space: ComponentMetrics.spaceSm }) {
          FormAction({ label: '创建', primary: true, actionId: 'local-files-create', available: !this.view.busy, onAction: (): void => { LocalWorkspaceRuntime.controller().create(); } })
          FormAction({ label: '取消', available: !this.view.busy, onAction: (): void => LocalWorkspaceRuntime.controller().cancelCreation() })
        }.width('100%')
      }.padding(ComponentMetrics.spaceMd).width('100%')
      Row() {
        Column() { this.files() }.width(this.wide() ? '38%' : this.view.selected ? 0 : '100%').height('100%')
          .visibility(this.wide() || !this.view.selected ? Visibility.Visible : Visibility.None)
        Column() { this.detail() }.layoutWeight(1).height('100%').visibility(this.wide() || this.view.selected ? Visibility.Visible : Visibility.None)
      }.layoutWeight(1).width('100%')
    }.id('local-workspace-pane').width('100%').height('100%').backgroundColor($r('app.color.panel_background'))
      .onAreaChange((_old: Area, area: Area): void => { this.paneWidth = Number(area.width); })
  }
}
