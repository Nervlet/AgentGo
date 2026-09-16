import { GitGraphRow, GitEdge } from '../model/RemoteWorkspaceModels';
import { gitGraphEdgeSegment, gitGraphNodeX } from '../model/GitGraphLayout';

/** The canvas uses vp throughout so edges reach both row boundaries on dense displays. */
@Component
export struct GitGraphMark {
  @Prop @Watch('draw') row: GitGraphRow;
  @Prop @Watch('draw') graphWidth: number = 28;
  @Prop @Watch('draw') rowHeight: number = 52;
  @Prop @Watch('draw') selected: boolean = false;
  private context: CanvasRenderingContext2D = new CanvasRenderingContext2D(new RenderingContextSettings(true));
  private ready: boolean = false;
  private color(index: number): string {
    const colors: string[] = ['#5281DC', '#AB70CD', '#28A08C', '#D89143', '#D56884', '#709744'];
    return colors[index % colors.length];
  }
  private circle(x: number, y: number, radius: number): void {
    this.context.beginPath(); this.context.arc(x, y, radius, 0, Math.PI * 2);
  }
  private draw(): void {
    if (!this.ready) return;
    const context = this.context;
    context.clearRect(0, 0, this.graphWidth, this.rowHeight);
    context.lineWidth = 1.8; context.lineCap = 'round'; context.lineJoin = 'round';
    this.row.edges.forEach((edge: GitEdge) => {
      context.strokeStyle = this.color(edge.colorIndex);
      const segment = gitGraphEdgeSegment(edge, this.rowHeight);
      context.beginPath(); context.moveTo(segment.fromX, segment.fromY);
      if (segment.fromX === segment.toX) context.lineTo(segment.toX, segment.toY);
      else context.bezierCurveTo(segment.fromX, segment.controlFromY, segment.toX, segment.controlToY, segment.toX, segment.toY);
      context.stroke();
    });
    const x = gitGraphNodeX(this.row.lane), y = this.rowHeight / 2;
    const current = this.row.commit.refs.split(', ').some((ref: string) => ref === 'HEAD' || ref.startsWith('HEAD -> '));
    const radius = this.row.commit.parents.length > 1 ? 4.5 : 3.5;
    // Clear behind the node; the row's selected/theme background shows through.
    context.globalCompositeOperation = 'destination-out'; this.circle(x, y, radius + 1.8); context.fill();
    context.globalCompositeOperation = 'source-over'; context.fillStyle = this.color(this.row.colorIndex); context.strokeStyle = this.color(this.row.colorIndex);
    this.circle(x, y, radius);
    if (this.row.commit.parents.length > 1) context.stroke(); else context.fill();
    if (current || this.selected) { context.lineWidth = 1.4; this.circle(x, y, radius + 3); context.stroke(); }
  }
  build() {
    Canvas(this.context).width(this.graphWidth).height(this.rowHeight).accessibilityLevel('no')
      .onReady(() => { this.ready = true; this.draw(); })
      .onSizeChange(() => this.draw())
  }
}
