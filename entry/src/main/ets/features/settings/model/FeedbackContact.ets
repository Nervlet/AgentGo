import { localized } from '../../../shared/i18n/Localization';
import { FeedbackDraft, FeedbackImage, FeedbackKind, validFeedbackDraft } from './FeedbackDraft';

export const FEEDBACK_EMAIL: string = 'aozhuhan@gmail.com';
export const FEEDBACK_GUIDE_URL: string = 'https://nervlet.github.io/agentgo-website/support.html';

export interface FeedbackMail {
  subject: string;
  body: string;
}

export function feedbackKindLabel(kind: FeedbackKind): string {
  switch (kind) {
    case 'complaint': return localized($r('app.string.settings_report_a_complaint_9'));
    case 'privacy': return localized($r('app.string.settings_personal_information_request_10'));
    case 'security': return localized($r('app.string.settings_security_issue_11'));
    case 'feature': return localized($r('app.string.settings_feature_suggestion_12'));
    case 'experience': return localized($r('app.string.settings_user_experience_13'));
    default: return localized($r('app.string.settings_report_an_issue_14'));
  }
}

export function feedbackMail(draft: FeedbackDraft, appVersion: string): FeedbackMail {
  if (!validFeedbackDraft(draft) || !draft.message.trim()) throw new Error(localized($r('app.string.settings_describe_the_issue_or_complaint_15')));
  const subject: string = 'AgentGo ' + feedbackKindLabel(draft.kind);
  const lines: string[] = [localized($r('app.string.settings_type_16')) + feedbackKindLabel(draft.kind), localized($r('app.string.settings_app_version_17')) + appVersion,
    localized($r('app.string.settings_reply_via_18')) + (draft.contact.trim() || localized($r('app.string.settings_please_reply_to_this_email_19'))), '', draft.message.trim()];
  if (draft.images.length > 0) {
    lines.push('', localized($r('app.string.settings_selected_screenshots_20')) + draft.images.map((image: FeedbackImage): string => image.name).join('、'));
  }
  if (draft.diagnostics) lines.push('', localized($r('app.string.settings_diagnostic_summary_attached_by_the_user_21')), draft.diagnostics);
  return { subject, body: lines.join('\r\n') };
}

export function feedbackCopyText(draft: FeedbackDraft, appVersion: string): string {
  const mail = feedbackMail(draft, appVersion);
  return localized($r('app.string.settings_to_22')) + FEEDBACK_EMAIL + localized($r('app.string.settings_subject_23')) + mail.subject + '\r\n\r\n' + mail.body;
}
