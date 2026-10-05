import { WorkbenchIcon } from '../../../shared/components/WorkbenchIcon';
import { ActionLabel } from '../../../shared/components/ActionLabel';

/** Sidebar content only: persistence, navigation guards and terminal lifetime stay with the caller. */
@Component
export struct SessionManagementPage {
  @Prop globalSession: boolean = false;
  @Prop kind: string = 'task';
  @Prop name: string = '';
  @Prop projectName: string = '';
  @Prop hostName: string = '';
  @Prop directory: string = '';
  onInsertDirectory: () => void = (): void => {};
  @Prop archived: boolean = false;
  @Prop archiveCount: number = 0;
  @Prop restoreCount: number = 0;
  @Prop deleteCount: number = 0;
  @Prop deletionProgress: boolean = false;
  @Prop remoteDeleted: boolean = false;
  @Prop removedHost: boolean = false;
  @Prop lastRecords: boolean = false;
  @Prop busy: boolean = false;
  @Prop error: string = '';
  @Prop deleteConfirm: boolean = false;
  onName: (value: string) => void = (_value: string): void => {};
  onSave: () => void = (): void => {};
  onRegenerateTitle: () => void = (): void => {};
  onToggleArchive: () => void = (): void => {};
  onRestoreArchived: () => void = (): void => {};
  onEditProject: () => void = (): void => {};
  onRequestDelete: () => void = (): void => {};
  onCancelDelete: () => void = (): void => {};
  onDelete: () => void = (): void => {};
  onBack: () => void = (): void => {};

  private itemName(): string { return this.kind === 'project' ? '项目' : '会话'; }
  private confirming(): boolean { return this.deleteCount > 0 && this.deleteConfirm; }
  @Builder private action(id: string, title: string, icon: string, action: () => void) {
    Button({ type: ButtonType.Normal }) { ActionLabel({ label: title, icon }) }.id(id).height(44).width('100%').fontSize(13).borderRadius(8)
      .backgroundColor($r('app.color.raised_background')).fontColor($r('app.color.text_primary'))
      .enabled(!this.busy).onClick(action)
  }
  @Builder private details() {
    Column({ space: 8 }) {
      Column({ space: 6 }) {
        Row() {
          Text(this.itemName() + '名称').fontSize(12).fontColor($r('app.color.text_secondary')).layoutWeight(1)
          if (this.archived) Text('已归档').fontSize(11).fontColor($r('app.color.text_muted'))
        }.width('100%')
        TextInput({ text: this.name, placeholder: '输入' + this.itemName() + '名称' }).id('management-name')
          .height(44).width('100%').fontSize(14).maxLength(80).borderRadius(8).padding({ left: 8, right: 8 })
          .fontColor($r('app.color.text_primary')).placeholderColor($r('app.color.text_muted'))
          .backgroundColor($r('app.color.raised_background')).enabled(!this.busy && !this.deletionProgress).onChange(this.onName)
      }.width('100%')
      Button(this.busy ? '正在处理…' : '保存名称', { type: ButtonType.Normal }).id('management-save-name')
        .height(44).width('100%').fontSize(13).borderRadius(8)
        .backgroundColor($r('app.color.text_primary')).fontColor($r('app.color.app_background'))
        .enabled(!this.busy && !this.deletionProgress && this.name.trim().length > 0).onClick(this.onSave)
      if (this.kind === 'task' && !this.archived) this.action('management-regenerate-title', '重新生成标题', 'refresh', this.onRegenerateTitle)
      if (this.error) Text(this.error).id('management-error').fontSize(12).lineHeight(18)
        .fontColor($r('app.color.error_color')).width('100%').wordBreak(WordBreak.BREAK_ALL)
      if (this.kind === 'project') this.action('management-edit-project', '项目设置', 'edit', this.onEditProject)
      if (this.globalSession) {
        Text('全局会话 · 手机执行').fontSize(12).fontColor($r('app.color.text_secondary')).width('100%')
      } else if (this.kind === 'task' || this.directory.length > 0) {
        Divider().color($r('app.color.divider_color'))
        Column({ space: 5 }) {
          if (this.kind === 'task') Text(this.projectName).fontSize(12).fontColor($r('app.color.text_secondary')).width('100%').wordBreak(WordBreak.BREAK_ALL)
          Text(this.hostName).id('management-host').fontSize(13).fontColor($r('app.color.text_primary')).width('100%').wordBreak(WordBreak.BREAK_ALL)
          Text(this.directory).id('management-directory').fontSize(12).lineHeight(18).fontFamily('monospace')
            .fontColor($r('app.color.text_secondary')).width('100%').wordBreak(WordBreak.BREAK_ALL).copyOption(CopyOptions.InApp)
          Text('长按目录可复制').fontSize(11).fontColor($r('app.color.text_muted')).width('100%')
          if (this.kind === 'task') {
          Button({ type: ButtonType.Normal }) { ActionLabel({ label: '插入目录到草稿', icon: 'folder' }) }.id('management-insert-directory').height(44).width('100%')
            .fontSize(12).borderRadius(8).backgroundColor($r('app.color.raised_background')).fontColor($r('app.color.text_primary'))
            .enabled(!this.busy && !this.archived).onClick(this.onInsertDirectory)
          }
        }.width('100%').alignItems(HorizontalAlign.Start)
      }
      Divider().color($r('app.color.divider_color'))
      if (this.kind === 'project') {
        if (this.archiveCount > 0) this.action('management-toggle-archive', '归档 ' + this.archiveCount + ' 个会话', 'archive', this.onToggleArchive)
        if (this.restoreCount > 0 && !this.removedHost) this.action('management-restore-archived', '恢复 ' + this.restoreCount + ' 个会话', 'refresh', this.onRestoreArchived)
        if (this.archiveCount === 0 && this.deleteCount === 0) Text('暂无已开始的会话，草稿保留。').fontSize(11).fontColor($r('app.color.text_secondary')).width('100%')
      } else if (this.deletionProgress) {
        Text('删除未完成，只能继续清理。').fontSize(11).lineHeight(18).fontColor($r('app.color.text_secondary')).width('100%')
      } else if (this.archived && this.removedHost) {
        Text('原 SSH 连接已移除，只能清理本机记录。').fontSize(11).lineHeight(18).fontColor($r('app.color.text_secondary')).width('100%')
      } else {
        Text(this.archived ? '恢复后重新显示在列表中。' : '归档后移入归档列表，可随时恢复。')
          .fontSize(11).lineHeight(18).fontColor($r('app.color.text_secondary')).width('100%')
        this.action('management-toggle-archive', this.archived ? '恢复会话' : '归档会话', this.archived ? 'refresh' : 'archive', this.onToggleArchive)
      }
      if (this.deleteCount > 0) {
        if (this.confirming()) this.confirmation()
        else {
          Button({ type: ButtonType.Normal }) {
            ActionLabel({ label: this.kind === 'project' ? '删除 ' + this.deleteCount + ' 个归档会话' : this.deletionProgress ? '继续清理' :
              this.removedHost ? '删除本机归档' : '彻底删除会话', icon: 'trash', color: $r('app.color.error_color') })
          }.id('management-request-delete')
            .height(44).width('100%').fontSize(13).borderRadius(8)
            .backgroundColor($r('app.color.raised_background')).fontColor($r('app.color.error_color'))
            .enabled(!this.busy).onClick(this.onRequestDelete)
        }
      }
    }.width('100%').alignItems(HorizontalAlign.Start)
  }
  @Builder private confirmation() {
    Column({ space: 8 }) {
      Text((this.kind === 'project' ? '删除 ' + this.deleteCount + ' 个归档会话：' : this.deletionProgress ? '继续清理：' : '彻底删除：') + '「' + this.name + '」').fontSize(13).lineHeight(19).fontWeight(FontWeight.Medium)
        .fontColor($r('app.color.text_primary')).width('100%').wordBreak(WordBreak.BREAK_ALL)
      Text(this.remoteDeleted ? '远端 Pi 会话已删除，将继续清理手机记录。' : this.globalSession ? '删除手机聊天记录和 Agent 上下文，无法恢复。' : this.removedHost ?
        '原连接已移除，仅清理手机记录。远程 Pi 会话和项目文件保留。' : '删除手机记录和对应远程 Pi 会话，无法恢复。项目代码文件保留。')
        .fontSize(12).lineHeight(19).fontColor($r('app.color.text_secondary')).width('100%')
      if (this.kind === 'project') Text('普通会话和草稿保留；失败的会话可继续清理。').fontSize(12).lineHeight(19).fontColor($r('app.color.text_secondary')).width('100%')
      if (this.lastRecords) Text('最后一条记录删除后，项目入口和绑定也会移除。远程目录保留。').fontSize(12).lineHeight(19).fontColor($r('app.color.text_secondary')).width('100%')
      Button('保留历史', { type: ButtonType.Normal }).id('management-cancel-delete').height(44).width('100%').fontSize(13).borderRadius(8)
        .backgroundColor($r('app.color.raised_background')).fontColor($r('app.color.text_primary'))
        .enabled(!this.busy).onClick(this.onCancelDelete)
      Button(this.busy ? '正在清理…' : this.deletionProgress ? '继续清理' : '确认删除', { type: ButtonType.Normal }).id('management-confirm-delete')
        .height(44).width('100%').fontSize(13).borderRadius(8)
        .backgroundColor($r('app.color.raised_background')).fontColor($r('app.color.error_color'))
        .enabled(!this.busy).onClick(this.onDelete)
    }.id('management-delete-confirmation').width('100%').padding(8).alignItems(HorizontalAlign.Start)
      .border({ width: 1, color: $r('app.color.divider_color') }).borderRadius(8)
  }
  build() {
    Column() {
      Row() {
        Button({ type: ButtonType.Normal }) { WorkbenchIcon({ name: 'chevron-left', iconSize: 20 }) }
          .id('management-back').width(44).height(44).padding(0).backgroundColor(Color.Transparent).enabled(!this.busy)
          .accessibilityText(this.confirming() ? '取消清理' : '返回项目与会话')
          .onClick(() => { if (this.confirming()) this.onCancelDelete(); else this.onBack(); })
        Text('管理' + this.itemName()).fontSize(14).fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.text_primary')).layoutWeight(1).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
      }.height(44).width('100%').border({ width: { bottom: 1 }, color: $r('app.color.divider_color') })
      Scroll() {
        Column() { this.details() }.width('100%').padding(8).alignItems(HorizontalAlign.Start)
      }.width('100%').layoutWeight(1).align(Alignment.Top).scrollBar(BarState.Auto).scrollBarWidth(3)
    }.id('session-management-page').width('100%').height('100%').backgroundColor($r('app.color.app_background'))
  }
}
