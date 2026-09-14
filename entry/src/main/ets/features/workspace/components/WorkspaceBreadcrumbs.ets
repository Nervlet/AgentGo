import { WorkspaceBreadcrumb, workspaceBreadcrumbs } from '../model/RemoteWorkspaceModels';
import { WorkbenchIcon } from '../../../shared/components/WorkbenchIcon';

@Component
export struct WorkspaceBreadcrumbs {
  @Prop @Watch('revealCurrent') directory: string = '';
  @Prop @Watch('revealCurrent') path: string = '';
  @Prop @Watch('revealCurrent') filePath: string = '';
  onNavigate: (path: string) => void = (_path: string): void => {};
  private scroller: Scroller = new Scroller();
  private revealTimer: number = -1;

  aboutToAppear(): void { this.revealCurrent(); }
  aboutToDisappear(): void { if (this.revealTimer >= 0) clearTimeout(this.revealTimer); }
  private crumbs(): WorkspaceBreadcrumb[] { return workspaceBreadcrumbs(this.directory, this.path, this.filePath); }
  private revealCurrent(): void {
    if (this.revealTimer >= 0) clearTimeout(this.revealTimer);
    this.revealTimer = setTimeout(() => {
      this.revealTimer = -1;
      this.scroller.scrollToIndex(this.crumbs().length - 1, false, ScrollAlign.AUTO);
    }, 40);
  }

  build() {
    List({ scroller: this.scroller, space: 0 }) {
      ForEach(this.crumbs(), (crumb: WorkspaceBreadcrumb, index: number) => {
        ListItem() {
          Row({ space: 0 }) {
            if (index > 0) WorkbenchIcon({ name: 'chevron-right', iconSize: 10, color: $r('app.color.text_muted') })
            Button({ type: ButtonType.Normal }) {
              Text(crumb.label).fontSize(12).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
                .fontColor(index === this.crumbs().length - 1 ? $r('app.color.text_primary') : $r('app.color.text_secondary'))
                .fontWeight(index === this.crumbs().length - 1 ? FontWeight.Medium : FontWeight.Normal)
            }.id(crumb.file ? 'remote-breadcrumb-file' : 'remote-breadcrumb-' + crumb.path)
              .height(44).constraintSize({ minWidth: 44, maxWidth: 180 }).padding({ left: 8, right: 8 })
              .borderRadius(6).backgroundColor(Color.Transparent).enabled(!crumb.file)
              .accessibilityText(crumb.file ? '当前文件 ' + crumb.label : '打开目录 ' + crumb.label)
              .onClick(() => this.onNavigate(crumb.path))
          }.height(44)
        }
      }, (crumb: WorkspaceBreadcrumb) => (crumb.file ? 'file:' : 'directory:') + crumb.path + ':' + crumb.label)
    }.id('remote-breadcrumbs').height(44).width('100%').listDirection(Axis.Horizontal)
      .scrollBar(BarState.Off).edgeEffect(EdgeEffect.None)
      .onAreaChange(() => this.revealCurrent())
  }
}
