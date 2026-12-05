import { localized } from '../../../shared/i18n/Localization';
import { windowSupportsSplit } from '../../../shared/model/WindowLayout';
export type SettingsPageRoute = 'identity' | 'general' | 'cloud-sync' | 'overview' | 'connections' | 'local-environments' | 'host' | 'credentials' | 'accounts' | 'agents' | 'mcp' | 'web-access' | 'agent-browser' | 'network' | 'appearance' | 'terminal' | 'about';
export type SettingsCategory = 'identity' | 'general' | 'cloud-sync' | 'connections' | 'local-environments' | 'credentials' | 'accounts' | 'agents' | 'mcp' | 'web-access' | 'agent-browser' | 'network' | 'appearance' | 'terminal' | 'about';

/** Built-in Agent features that share one settings page. */
export function isFeaturePage(page: string): boolean { return page === 'web-access' || page === 'agent-browser'; }

export function settingsUseSplit(width: number): boolean {
  return windowSupportsSplit(width);
}

export function settingsSidebarWidth(width: number): number {
  return settingsUseSplit(width) ? Math.max(176, Math.min(224, Math.round(width * 0.24))) : 0;
}

export function settingsCategory(pages: SettingsPageRoute[]): SettingsCategory {
  const page = pages[pages.length - 1];
  if (page === 'local-environments' || ((page === 'host' || page === 'credentials') && pages.includes('local-environments')))
    return 'local-environments';
  if (page === 'identity' || page === 'general' || page === 'cloud-sync' || page === 'accounts' || page === 'agents' || page === 'mcp' || page === 'web-access' || page === 'agent-browser' || page === 'network' || page === 'credentials' || page === 'appearance' || page === 'terminal' || page === 'about') return page;
  return 'connections';
}

/** A wide overview selects its first category; resizing an editor never changes its route. */
export function adaptSettingsPages(pages: SettingsPageRoute[], width: number): SettingsPageRoute[] {
  return settingsUseSplit(width) && pages[pages.length - 1] === 'overview' ? pages.concat(['connections']) : pages;
}

export function selectSettingsCategory(pages: SettingsPageRoute[], category: SettingsCategory): SettingsPageRoute[] {
  if (pages.length > 0 && pages[pages.length - 1] !== 'overview' && settingsCategory(pages) === category) return pages;
  return ['overview', category];
}

export function settingsRootDetail(pages: SettingsPageRoute[]): boolean {
  const page = pages[pages.length - 1];
  return (page === 'identity' || page === 'general' || page === 'cloud-sync' || page === 'connections' || page === 'local-environments' || page === 'credentials' || page === 'accounts' || page === 'agents' || page === 'mcp' || isFeaturePage(page) || page === 'network' || page === 'appearance' || page === 'terminal' || page === 'about') && (pages.length === 1 || pages[pages.length - 2] === 'overview');
}

// Page navigation is independent from temporary workbench overlays.
export function openSettingsPage(pages: SettingsPageRoute[], target: SettingsPageRoute, parent?: SettingsPageRoute): SettingsPageRoute[] {
  const stack = parent ? openSettingsPage(pages, parent) : pages;
  const existing = stack.indexOf(target);
  return existing < 0 ? stack.concat([target]) : stack.slice(0, existing + 1);
}

export function backSettingsPage(pages: SettingsPageRoute[], width: number = 0): SettingsPageRoute[] {
  if (settingsUseSplit(width) && settingsRootDetail(pages)) return [];
  return pages.slice(0, -1);
}

export interface SettingsNavigationItem {
  category: SettingsCategory;
  icon: string;
  title: string;
}
export interface SettingsNavigationGroup {
  title: string;
  items: SettingsNavigationItem[];
}
export function settingsGroups(showLocalEnvironments: boolean = false): SettingsNavigationGroup[] {
  const connections: SettingsNavigationItem[] = [
    { category: 'connections', icon: 'server', title: localized($r('app.string.settings_ssh_connections_48')) }
  ];
  if (showLocalEnvironments) connections.push({ category: 'local-environments', icon: 'terminal',
    title: localized($r('app.string.settings_local_development_environments')) });
  connections.push(
    { category: 'credentials', icon: 'key', title: localized($r('app.string.settings_keys_passwords_50')) },
    { category: 'network', icon: 'globe', title: localized($r('app.string.settings_network_acceleration_263')) });
  return [
    { title: localized($r('app.string.settings_connections_47')), items: connections },
    { title: localized($r('app.string.settings_agent_group')), items: [
      { category: 'accounts', icon: 'agent', title: localized($r('app.string.settings_model_services_52')) },
      { category: 'agents', icon: 'file', title: localized($r('app.string.settings_agent_instructions')) },
      { category: 'mcp', icon: 'plug', title: localized($r('app.string.settings_mcp_services_55')) },
      { category: 'web-access', icon: 'search', title: localized($r('app.string.settings_web_access')) },
      { category: 'agent-browser', icon: 'browser', title: localized($r('app.string.settings_agent_browser')) }
    ] },
    { title: localized($r('app.string.settings_application_group')), items: [
      { category: 'identity', icon: 'key', title: localized($r('app.string.identity_title')) },
      { category: 'general', icon: 'settings', title: localized($r('app.string.settings_general_preferences')) },
      { category: 'cloud-sync', icon: 'globe', title: localized($r('app.string.sync_title')) },
      { category: 'appearance', icon: 'palette', title: localized($r('app.string.settings_app_appearance_60')) },
      { category: 'terminal', icon: 'terminal', title: localized($r('app.string.settings_terminal')) }
    ] }
  ];
}
