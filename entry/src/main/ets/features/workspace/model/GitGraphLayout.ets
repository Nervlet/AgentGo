import { GitEdge, GitGraphRow } from './RemoteWorkspaceModels';

export function gitGraphNodeX(lane: number, laneWidth: number = 14, inset: number = 14): number {
  return inset + lane * laneWidth;
}
export function gitGraphWidth(rows: GitGraphRow[], laneWidth: number = 14, inset: number = 14): number {
  let lanes = 1;
  rows.forEach((row: GitGraphRow) => { lanes = Math.max(lanes, row.lanes); });
  return inset * 2 + (lanes - 1) * laneWidth;
}
export interface GitGraphSegment { fromX: number; fromY: number; toX: number; toY: number; controlFromY: number; controlToY: number; }
// Vertical tangents keep adjacent rows continuous even when their heights differ.
export function gitGraphEdgeSegment(edge: GitEdge, rowHeight: number, laneWidth: number = 14, inset: number = 14): GitGraphSegment {
  const fromY = edge.upper ? 0 : rowHeight / 2, toY = edge.upper ? rowHeight / 2 : rowHeight;
  const bend = (toY - fromY) / 2;
  return { fromX: gitGraphNodeX(edge.from, laneWidth, inset), fromY, toX: gitGraphNodeX(edge.to, laneWidth, inset), toY,
    controlFromY: fromY + bend, controlToY: toY - bend };
}
export function gitGraphEdgePath(edge: GitEdge, rowHeight: number, laneWidth: number = 14, inset: number = 14): string {
  const segment = gitGraphEdgeSegment(edge, rowHeight, laneWidth, inset);
  const start = 'M ' + segment.fromX + ' ' + segment.fromY;
  if (segment.fromX === segment.toX) return start + ' L ' + segment.toX + ' ' + segment.toY;
  return start + ' C ' + segment.fromX + ' ' + segment.controlFromY + ' ' + segment.toX + ' ' + segment.controlToY + ' ' + segment.toX + ' ' + segment.toY;
}
