import { ComponentMetrics as M } from '../../../shared/model/ComponentMetrics';
import { SettingsPageRoute } from './SettingsNavigation';

export type SettingsContentKind = 'reading' | 'list' | 'form' | 'editor';

/** The shell gives each category room for its widest view. Nested forms may use a narrower column. */
export function settingsContentKind(route: SettingsPageRoute | ''): SettingsContentKind {
  if (route === 'agents') return 'editor';
  if (route === 'host') return 'form';
  if (route === 'connections' || route === 'local-environments' || route === 'credentials' || route === 'accounts' || route === 'mcp') return 'list';
  return 'reading';
}

export function settingsContentMaxWidth(kind: SettingsContentKind): number {
  const bodyWidth = kind === 'list' ? M.settingsListMaxWidth : kind === 'editor' ? M.settingsEditorMaxWidth :
    kind === 'form' ? M.formMaxWidth : M.settingsContentMaxWidth;
  return bodyWidth + 2 * M.pageInset;
}

export function settingsContentWidth(paneWidth: number, kind: SettingsContentKind): number {
  return Number.isFinite(paneWidth) ? Math.max(0, Math.min(paneWidth, settingsContentMaxWidth(kind))) : 0;
}
