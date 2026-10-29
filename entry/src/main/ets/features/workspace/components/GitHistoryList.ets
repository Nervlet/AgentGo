import { localized } from '../../../shared/i18n/Localization';
import { GitCommit, GitGraphRow } from '../model/WorkspaceModels';
import { GitRefLabel, gitRefLabels, gitCommitDate, gitHistoryRowHeight } from '../model/GitHistoryPresentation';
import { gitGraphWidth } from '../model/GitGraphLayout';
import { WorkspaceListData } from '../model/WorkspaceListData';
import { GitGraphMark } from './GitGraphMark';
import { WorkbenchIcon } from '../../../shared/components/WorkbenchIcon';
import { AppAppearance, defaultAppAppearance } from '../../../core/settings/AppAppearance';
import { ComponentMetrics as M } from '../../../shared/model/ComponentMetrics';
import { FormAction } from '../../../shared/components/FormAction';

interface HistoryDisplayRow { graph: GitGraphRow; labels: GitRefLabel[]; height: number; date: string; }
@Component
export struct GitHistoryList {
  @StorageProp('appLanguageRevision') private appLanguageRevision: number = 0;
  private localized(resource: Resource, ...args: Array<string | number>): string {
    this.appLanguageRevision;
    return localized(resource, ...args);
  }

  @Prop @Watch('prepare') graph: GitGraphRow[] = [];
  @Prop selectedHash: string = '';
  @Prop @Watch('resetFilter') ref: string = '';
  @Prop refs: string[] = [];
  @Prop loading: boolean = false;
  @Prop error: string = '';
  @Prop more: boolean = false;
  @Prop availableWidth: number = 320;
  @StorageProp('appAppearance') @Watch('prepare') private appearance: AppAppearance = defaultAppAppearance();
  @StorageProp('appAccentColor') private accent: string = '#4B78E6';
  @StorageProp('appAccentBackground') private accentBackground: string = '#EAF0FF';
  onSelect: (commit: GitCommit) => void = () => {};
  onFilter: (ref: string) => void = () => {};
  onMore: () => void = () => {};
  onRetry: () => void = () => {};
  private rows: WorkspaceListData<HistoryDisplayRow> = new WorkspaceListData<HistoryDisplayRow>();
  private vertical: Scroller = new Scroller();
  private horizontal: Scroller = new Scroller();
  @State private graphWidth: number = 28;
  aboutToAppear(): void { this.prepare(); }
  private prepare(): void {
    this.graphWidth = gitGraphWidth(this.graph);
    this.rows.replace(this.graph.map((graph: GitGraphRow): HistoryDisplayRow => ({ graph,
      labels: gitRefLabels(graph.commit.refs), height: gitHistoryRowHeight(graph.commit, this.appearance.fontSize),
      date: gitCommitDate(graph.commit.timestamp) })));
  }
  private resetFilter(): void {
    this.vertical.scrollTo({ xOffset: 0, yOffset: 0 });
    this.horizontal.scrollTo({ xOffset: 0, yOffset: 0 });
  }
  private contentWidth(): number { return Math.max(this.availableWidth, this.graphWidth + 210 * this.appearance.fontSize / 14 + 16); }
  private labelWidth(count: number): number { return Math.max(60, Math.min(180, (this.contentWidth() - this.graphWidth - 44) / Math.min(2, count))); }
  private labelText(label: GitRefLabel): string {
    return (label.current && label.name !== 'HEAD' ? 'HEAD · ' : label.kind === 'tag' ? this.localized($r('app.string.workspace_tag')) : '') + label.name;
  }
  @Builder private branchMenu() {
    Menu() {
      MenuItem({ content: this.localized($r('app.string.workspace_all_branches')) }).onClick(() => this.onFilter(''))
      ForEach(this.refs, (ref: string) => {
        MenuItem({ content: ref.replace(/^refs\/(heads|remotes)\//, '') }).onClick(() => this.onFilter(ref))
      }, (ref: string) => ref)
    }
  }
  @Builder private historyToolbar() {
    Row({ space: M.spaceXs }) {
      // Branch picker: a menu anchor styled as a select field, so it keeps a custom Button.
      Button({ type: ButtonType.Normal }) {
        Row({ space: 6 }) {
          WorkbenchIcon({ name: 'git', iconSize: 15 })
          Text(this.ref.replace(/^refs\/(heads|remotes)\//, '') || this.localized($r('app.string.workspace_all_branches'))).fontSize(M.typeCaption)
            .fontColor($r('app.color.text_primary')).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1)
          WorkbenchIcon({ name: 'chevron-down', iconSize: 13 })
        }.width('100%')
      }.id('remote-branch-filter').constraintSize({ minHeight: M.touchSize }).layoutWeight(1).padding({ left: 10, right: M.spaceSm })
        .backgroundColor(Color.Transparent).bindMenu(this.branchMenu).accessibilityText($r('app.string.workspace_filter_commit_branches'))
      if (this.graph.length > 0) Text(this.localized($r('app.string.workspace_commit_count'), this.graph.length)).fontSize(M.typeCaption).fontColor($r('app.color.text_muted')).margin({ right: 10 })
    }.width('100%').constraintSize({ minHeight: M.touchSize }).border({ width: { bottom: 0.5 }, color: $r('app.color.divider_color') })
  }
  @Builder private commitRow(row: HistoryDisplayRow) {
    Button({ type: ButtonType.Normal, stateEffect: false }) {
      Row({ space: 0 }) {
        GitGraphMark({ row: row.graph, graphWidth: this.graphWidth, rowHeight: row.height, selected: this.selectedHash === row.graph.commit.hash })
        Column({ space: 3 }) {
          if (row.labels.length > 0) {
            Row({ space: 4 }) {
              ForEach(row.labels.slice(0, 2), (label: GitRefLabel) => {
                Text(this.labelText(label)).fontSize(10).fontWeight(label.current ? FontWeight.Medium : FontWeight.Normal)
                  .fontColor(label.current ? this.accent : $r('app.color.text_secondary'))
                  .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
                  .constraintSize({ maxWidth: this.labelWidth(row.labels.length) }).padding({ left: 5, right: 5, top: 2, bottom: 2 })
                  .backgroundColor(label.current ? this.accentBackground : $r('app.color.raised_background')).borderRadius(4)
              }, (label: GitRefLabel) => label.kind + ':' + label.name)
              if (row.labels.length > 2) Text('+' + (row.labels.length - 2)).fontSize(10).fontColor($r('app.color.text_muted'))
            }.width('100%').height(20 * this.appearance.fontSize / 14)
          }
          Text(row.graph.commit.subject || this.localized($r('app.string.workspace_no_commit_message'))).fontSize(12).fontWeight(FontWeight.Medium).lineHeight(19)
            .fontColor(this.selectedHash === row.graph.commit.hash ? this.accent : $r('app.color.text_primary'))
            .width('100%').maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
          Row({ space: 6 }) {
            Text(row.graph.commit.hash.slice(0, 7)).fontSize(10).fontFamily('monospace').fontColor($r('app.color.text_muted'))
            Text(row.graph.commit.author).fontSize(10).fontColor($r('app.color.text_secondary')).layoutWeight(1)
              .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
            Text(row.date).fontSize(10).fontColor($r('app.color.text_muted')).maxLines(1)
          }.width('100%').height(16 * this.appearance.fontSize / 14)
        }.layoutWeight(1).alignItems(HorizontalAlign.Start).padding({ left: 2, right: 12 })
      }.width('100%').height(row.height)
    }.id('remote-commit-' + row.graph.commit.hash.slice(0, 7)).width('100%').height(row.height).padding(0)
      .border({ radius: 0, width: 0 }).backgroundColor(this.selectedHash === row.graph.commit.hash ? this.accentBackground : Color.Transparent)
      .accessibilityText(row.graph.commit.subject + '，' + row.graph.commit.author + '，' + row.date + '，' + row.graph.commit.refs)
      .onClick(() => this.onSelect(row.graph.commit))
  }
  @Builder private feedback() {
    if (this.loading && this.graph.length === 0) {
      Row({ space: M.spaceSm }) {
        LoadingProgress().width(18).height(18)
        Text($r('app.string.workspace_reading_commits')).fontSize(M.typeCaption).fontColor($r('app.color.text_secondary'))
      }.width('100%').constraintSize({ minHeight: 64 }).justifyContent(FlexAlign.Center)
    } else if (this.error) {
      Column({ space: M.spaceSm }) {
        Text(this.error).fontSize(M.typeCaption).lineHeight(M.lineCaption).fontColor($r('app.color.text_secondary')).width('100%')
        FormAction({ actionId: 'remote-history-retry', label: this.localized($r('app.string.workspace_reload')), onAction: (): void => this.onRetry() })
      }.width('100%').padding(M.spaceMd).alignItems(HorizontalAlign.Start)
    } else if (this.graph.length === 0) {
      Text($r('app.string.workspace_this_repository_has_no_commits_yet')).fontSize(M.typeCaption).fontColor($r('app.color.text_muted')).width('100%')
        .constraintSize({ minHeight: 80 }).textAlign(TextAlign.Center)
    }
  }
  build() {
    Column() {
      this.historyToolbar()
      Scroll(this.horizontal) {
        List({ scroller: this.vertical, space: 0 }) {
          LazyForEach(this.rows, (row: HistoryDisplayRow) => {
            ListItem() { this.commitRow(row) }
          }, (row: HistoryDisplayRow) => row.graph.commit.hash + ':' + row.graph.commit.refs + ':' + row.graph.lane + ':' + row.graph.colorIndex + ':' + row.height + ':' + JSON.stringify(row.graph.edges))
          if (this.error || this.graph.length === 0) ListItem() { this.feedback() }
          if (this.more && this.graph.length > 0 && !this.error) {
            ListItem() {
              Row() {
                FormAction({ actionId: 'remote-history-more', quiet: true, available: !this.loading,
                  label: this.loading ? this.localized($r('app.string.workspace_loading')) : this.localized($r('app.string.workspace_load_earlier_commits')),
                  onAction: (): void => this.onMore() })
              }.width(this.availableWidth).justifyContent(FlexAlign.Center)
            }
          }
        }.id('git-history-list').width(this.contentWidth()).height('100%').cachedCount(4)
          .scrollBar(BarState.Auto).scrollBarWidth(2).edgeEffect(EdgeEffect.None)
      }.id('git-history-horizontal').width('100%').layoutWeight(1).scrollable(ScrollDirection.Horizontal)
        .scrollBar(BarState.Auto).scrollBarWidth(2).edgeEffect(EdgeEffect.None).align(Alignment.TopStart)
    }.width('100%').height('100%').clip(true)
  }
}
