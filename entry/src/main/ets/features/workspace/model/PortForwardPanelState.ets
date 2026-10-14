import { localized } from '../../../shared/i18n/Localization';
import { PortForwardRule, ForwardDirection, validateForwardRule } from '../../../core/forwarding/PortForwarding';

export interface PortForwardDraft {
  id: string; hostId: string; name: string; direction: ForwardDirection;
  listenPort: string; targetHost: string; targetPort: string;
  external: boolean; advanced: boolean; existing: boolean; original: string;
  expectedRevision?: string;
}
export interface PortForwardDraftPatch {
  name?: string; direction?: ForwardDirection; listenPort?: string; targetHost?: string; targetPort?: string;
  external?: boolean; advanced?: boolean;
}
function snapshot(draft: PortForwardDraft): string {
  return JSON.stringify([draft.name, draft.direction, draft.listenPort, draft.targetHost, draft.targetPort, draft.external]);
}
/** UI drafts live in the workbench, independently of the selected tool, project or screen width. */
@Observed
export class PortForwardPanelState {
  backRequest: number = 0;
  drafts: PortForwardDraft[] = [];
  get(hostId: string): PortForwardDraft | undefined { return this.drafts.find((draft: PortForwardDraft) => draft.hostId === hostId); }
  begin(hostId: string, id: string, rule?: PortForwardRule): void {
    if (this.get(hostId)) return;
    const draft: PortForwardDraft = { id, hostId, name: rule?.name ?? '', direction: rule?.direction ?? 'local',
      listenPort: rule?.listenPort.toString() ?? '', targetHost: rule?.targetHost ?? '127.0.0.1', targetPort: rule?.targetPort.toString() ?? '',
      external: rule?.bindAddress === '0.0.0.0', advanced: !!rule, existing: !!rule, original: '',
      expectedRevision: rule ? JSON.stringify(rule) : undefined };
    draft.original = snapshot(draft); this.drafts = this.drafts.concat([draft]);
  }
  update(hostId: string, patch: PortForwardDraftPatch): void {
    this.drafts = this.drafts.map((draft: PortForwardDraft): PortForwardDraft => {
      if (draft.hostId !== hostId) return draft;
      return { id: draft.id, hostId, name: patch.name ?? draft.name, direction: patch.direction ?? draft.direction,
        listenPort: patch.listenPort ?? draft.listenPort, targetHost: patch.targetHost ?? draft.targetHost,
        targetPort: patch.targetPort ?? draft.targetPort, external: patch.external ?? draft.external,
        advanced: patch.advanced ?? draft.advanced, existing: draft.existing, original: draft.original, expectedRevision: draft.expectedRevision };
    });
  }
  dirty(hostId: string): boolean { const draft = this.get(hostId); return !!draft && snapshot(draft) !== draft.original; }
  discard(hostId: string): void { this.drafts = this.drafts.filter((draft: PortForwardDraft) => draft.hostId !== hostId); }
}
export function draftForwardRule(draft: PortForwardDraft): PortForwardRule {
  return validateForwardRule({ id: draft.id, hostId: draft.hostId, name: draft.name.trim() || localized($r('app.string.workspace_port_name_2'), draft.targetPort.trim()),
    direction: draft.direction, bindAddress: draft.external ? '0.0.0.0' : '127.0.0.1',
    listenPort: Number(draft.listenPort.trim() || draft.targetPort), targetHost: draft.targetHost, targetPort: Number(draft.targetPort) });
}
export function forwardEndpoint(host: string, port: number): string { return (host.includes(':') ? '[' + host + ']' : host) + ':' + port; }
export function forwardBrowserUrl(rule: PortForwardRule): string { return rule.direction === 'local' ? 'http://127.0.0.1:' + rule.listenPort : ''; }
