// Recovery submissions are delivery records, never user-message navigation anchors.
const RECOVERY_PREFIX = 'agentgo:recovery:';
export const recoveryRequestId = requestId => RECOVERY_PREFIX + requestId;
export const isRecoveryRequest = requestId => requestId?.startsWith(RECOVERY_PREFIX) === true;
export const publicRequestId = requestId => isRecoveryRequest(requestId) ? requestId.slice(RECOVERY_PREFIX.length) : requestId;
export async function findSubmission(storage, conversationId, requestId, context) {
  return await storage.submissionByRequest(conversationId, requestId, context) ??
    await storage.submissionByRequest(conversationId, recoveryRequestId(requestId), context);
}
