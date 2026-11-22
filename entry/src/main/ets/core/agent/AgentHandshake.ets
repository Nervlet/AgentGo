import { localized } from '../../shared/i18n/Localization';
import { AgentResult } from './AgentProtocol';

/** Application contract, independent of the App release, Pi SDK, and archive identity.
 * Increment only for incompatible request, snapshot, or event semantics; additive features use capabilities. */
export const AGENT_API_VERSION: number = 1;

/** Keep cached connection errors tied to native resources when the App language changes. */
export class AgentHandshakeError extends Error {
  resource: Resource;
  constructor(resource: Resource) { super(localized(resource)); this.resource = resource; }
}

/** Data operations require a known API; the connection policy handles forward-only idle runtime updates separately. */
export function requireCompatibleAgent(hello: AgentResult): void {
  if (hello.protocolVersion !== 3) throw new AgentHandshakeError($r('app.string.agent_incompatible_remote_protocol_151'));
  if (hello.apiVersion !== AGENT_API_VERSION) throw new AgentHandshakeError($r('app.string.agent_remote_api_incompatible'));
  if (typeof hello.version !== 'string' || !/^[0-9A-Za-z._-]{1,80}$/.test(hello.version) ||
    typeof hello.runtimeSha256 !== 'string' || !/^[a-f0-9]{64}$/.test(hello.runtimeSha256))
    throw new AgentHandshakeError($r('app.string.agent_remote_identity_invalid'));
}
