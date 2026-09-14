import { GitGraphRow, GitEdge } from '../model/RemoteWorkspaceModels';
@Component
export struct GitGraphMark {
  @Prop row: GitGraphRow;
  private widthValue(): number { return Math.max(24, this.row.lanes * 12 + 8); }
  private commands(edge: GitEdge): string {
    const from = edge.from * 12 + 10, to = edge.to * 12 + 10;
    return edge.upper ? 'M' + from + ' 0 L' + to + ' 28' : 'M' + from + ' 28 C' + from + ' 42 ' + to + ' 42 ' + to + ' 56';
  }
  build() {
    Shape() {
      ForEach(this.row.edges, (edge: GitEdge) => {
        Path().commands(this.commands(edge)).fill(Color.Transparent).stroke($r('app.color.text_muted')).strokeWidth('1.3px')
      })
      Path().commands('M' + (this.row.lane * 12 + 6) + ' 28 a4 4 0 1 0 8 0 a4 4 0 1 0 -8 0')
        .fill($r('app.color.panel_background')).stroke($r('app.color.syntax_property')).strokeWidth('1.8px')
    }.viewPort({ x: 0, y: 0, width: this.widthValue() + 'px', height: '56px' })
      .width(this.widthValue()).height(56).accessibilityLevel('no')
  }
}
