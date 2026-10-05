export interface FeedbackTarget { id: string; message: string; }

export function messageFeedbackId(taskId: string, messageId: string, piEntryId: string = ''): string {
  return taskId + ':message:' + (piEntryId || messageId);
}
