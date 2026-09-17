import { util } from '@kit.ArkTS';

interface CodexReferenceAccount { chatgpt_account_id: string; }
interface CodexReferencePayload { 'https://api.openai.com/auth': CodexReferenceAccount; run: string; }

// Pi reads the public account ID from a JWT before issuing HTTP. This unsigned
// reference contains no credential; only the native transport can redeem it.
export function localCredentialReference(runId: string, accountId?: string): string {
  if (!accountId) return 'agentgo-key-' + runId;
  const payload: CodexReferencePayload = { 'https://api.openai.com/auth': { chatgpt_account_id: accountId }, run: runId };
  const encoded = new util.Base64Helper().encodeToStringSync(new util.TextEncoder().encodeInto(JSON.stringify(payload)));
  return 'eyJhbGciOiJub25lIn0.' + encoded + '.agentgo-reference';
}
