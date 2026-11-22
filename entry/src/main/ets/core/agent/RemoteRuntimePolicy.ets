import { AgentResult } from './AgentProtocol';
import { RemoteInstallation } from './RemoteBootstrap';
import { AgentHandshakeError } from './AgentHandshake';

export function runtimeVersionParts(value: string): number[] | undefined {
  if (typeof value !== 'string' || !/^(0|[1-9]\d*)\.(0|[1-9]\d*)\.(0|[1-9]\d*)$/.test(value)) return undefined;
  const parts = value.split('.').map((part: string): number => Number(part));
  return parts.every((part: number): boolean => Number.isSafeInteger(part)) ? parts : undefined;
}
export function compareRuntimeVersions(left: string, right: string): number {
  const a = runtimeVersionParts(left);
  const b = runtimeVersionParts(right);
  if (!a || !b) throw new AgentHandshakeError($r('app.string.agent_remote_identity_invalid'));
  for (let i = 0; i < 3; i++) if (a[i] !== b[i]) return a[i] < b[i] ? -1 : 1;
  return 0;
}

/** Runtime releases are immutable per platform. A newer service is never replaced by an older App. */
export function remoteRuntimeNeedsUpdate(hello: AgentResult, desired: RemoteInstallation): boolean {
  if (hello.protocolVersion !== 3) throw new AgentHandshakeError($r('app.string.agent_incompatible_remote_protocol_151'));
  if (typeof hello.version !== 'string' || typeof hello.runtimeSha256 !== 'string' || !/^[a-f0-9]{64}$/.test(hello.runtimeSha256))
    throw new AgentHandshakeError($r('app.string.agent_remote_identity_invalid'));
  const order = compareRuntimeVersions(hello.version, desired.version);
  if (order === 0 && hello.runtimeSha256 !== desired.sha256)
    throw new AgentHandshakeError($r('app.string.agent_remote_build_conflict'));
  return order < 0;
}
