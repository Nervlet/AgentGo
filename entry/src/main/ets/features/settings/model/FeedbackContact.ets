import { FeedbackDraft, FeedbackImage, FeedbackKind, validFeedbackDraft } from './FeedbackDraft';

export const FEEDBACK_EMAIL: string = 'aozhuhan@gmail.com';
export const FEEDBACK_GUIDE_URL: string = 'https://nervlet.github.io/agentgo-website/support.html';

export interface FeedbackMail {
  subject: string;
  body: string;
}

export function feedbackKindLabel(kind: FeedbackKind): string {
  switch (kind) {
    case 'complaint': return '投诉举报';
    case 'privacy': return '个人信息请求';
    case 'security': return '安全问题';
    case 'feature': return '功能建议';
    case 'experience': return '使用体验';
    default: return '问题反馈';
  }
}

export function feedbackMail(draft: FeedbackDraft, appVersion: string): FeedbackMail {
  if (!validFeedbackDraft(draft) || !draft.message.trim()) throw new Error('请填写需要反馈或投诉的具体事项');
  const subject: string = 'AgentGo ' + feedbackKindLabel(draft.kind);
  const lines: string[] = ['类型：' + feedbackKindLabel(draft.kind), '应用版本：' + appVersion,
    '回复方式：' + (draft.contact.trim() || '请回复本邮件'), '', draft.message.trim()];
  if (draft.images.length > 0) {
    lines.push('', '所选截图：' + draft.images.map((image: FeedbackImage): string => image.name).join('、'));
  }
  if (draft.diagnostics) lines.push('', '诊断摘要（用户已选择附带）：', draft.diagnostics);
  return { subject, body: lines.join('\r\n') };
}

export function feedbackCopyText(draft: FeedbackDraft, appVersion: string): string {
  const mail = feedbackMail(draft, appVersion);
  return '收件人：' + FEEDBACK_EMAIL + '\r\n主题：' + mail.subject + '\r\n\r\n' + mail.body;
}
