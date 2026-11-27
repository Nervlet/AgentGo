/** Presentation buckets for chat failures: reconnect the host, sign in again, or report the turn itself. */
export type AgentErrorKind = 'connection' | 'auth' | 'run';

/** A locally detected authorization problem that only a fresh sign-in resolves. */
export class AgentSignInRequiredError extends Error {}

const AUTH_CODES: string[] = ['AUTH_FAILED', 'INVALID_CREDENTIAL', 'CREDENTIAL_EXPIRED'];

const CONNECTION_CODES: string[] = ['NETWORK_ERROR', 'PROVIDER_UNAVAILABLE', 'REMOTE_NOT_RUNNING',
  'SERVER_UPDATING', 'SERVER_STOPPING', 'MAINTENANCE_REQUIRED', 'PROTOCOL_MISMATCH', 'CLIENT_API_MISMATCH',
  'HANDSHAKE_REQUIRED', 'SDK_MISSING', 'SDK_INCOMPATIBLE', 'RUNTIME_IDENTITY', 'UPGRADE_BUSY', 'UPGRADE_NOT_NEWER',
  'STATE_VERSION', 'STATE_CORRUPT', 'INVALID_EVENT'];

/**
 * Local failures carry no remote code, so they keep the transport treatment: an unknown error must never hide
 * the reconnect action. A remote code that is neither authorization nor transport belongs to the failed turn.
 */
export function agentErrorKind(code: string, signInRequired: boolean): AgentErrorKind {
  if (signInRequired) return 'auth';
  if (!code) return 'connection';
  if (AUTH_CODES.includes(code)) return 'auth';
  return CONNECTION_CODES.includes(code) ? 'connection' : 'run';
}

/** Label of the chat error strip; the reason itself stays one disclosure away. */
export function agentErrorLabel(kind: AgentErrorKind): Resource {
  if (kind === 'auth') return $r('app.string.chat_sign_in_required');
  return kind === 'run' ? $r('app.string.chat_turn_failed') : $r('app.string.chat_connection_failed');
}
