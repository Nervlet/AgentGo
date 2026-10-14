import { localized } from '../../../shared/i18n/Localization';
export type SettingsPageRoute = 'general' | 'membership' | 'overview' | 'connections' | 'host' | 'credentials' | 'accounts' | 'agents' | 'mcp' | 'task-cards' | 'plugins' | 'plugin-proxy' | 'terminal' | 'feedback' | 'about';
export type SettingsCategory = 'general' | 'membership' | 'connections' | 'credentials' | 'accounts' | 'agents' | 'mcp' | 'task-cards' | 'plugins' | 'terminal' | 'feedback' | 'about';

export function settingsUseSplit(width: number): boolean {
  return Number.isFinite(width) && width >= 600;
}

export function settingsSidebarWidth(width: number): number {
  return settingsUseSplit(width) ? Math.max(176, Math.min(208, Math.round(width * 0.20))) : 0;
}

export function settingsCategory(pages: SettingsPageRoute[]): SettingsCategory {
  const page = pages[pages.length - 1];
  if (page === 'plugin-proxy') return 'plugins';
  if (page === 'general' || page === 'membership' || page === 'accounts' || page === 'agents' || page === 'mcp' || page === 'task-cards' || page === 'plugins' || page === 'credentials' || page === 'terminal' || page === 'feedback' || page === 'about') return page;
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
  return (page === 'general' || page === 'membership' || page === 'connections' || page === 'credentials' || page === 'accounts' || page === 'agents' || page === 'mcp' || page === 'task-cards' || page === 'plugins' || page === 'terminal' || page === 'feedback' || page === 'about') && (pages.length === 1 || pages[pages.length - 2] === 'overview');
}

// Page navigation is independent from temporary workbench overlays.
export function openSettingsPage(pages: SettingsPageRoute[], target: SettingsPageRoute): SettingsPageRoute[] {
  const existing = pages.indexOf(target);
  return existing < 0 ? pages.concat([target]) : pages.slice(0, existing + 1);
}

export function backSettingsPage(pages: SettingsPageRoute[], width: number = 0): SettingsPageRoute[] {
  if (settingsUseSplit(width) && settingsRootDetail(pages)) return [];
  return pages.slice(0, -1);
}

export interface SettingsNavigationItem {
  category: SettingsCategory;
  icon: string;
  title: string;
  description: string;
}
export interface SettingsNavigationGroup {
  title: string;
  items: SettingsNavigationItem[];
}
export function settingsGroups(): SettingsNavigationGroup[] { return [
  { title: localized($r('app.string.settings_personal_44')), items: [{ category: 'membership', icon: 'shield', title: localized($r('app.string.settings_account_membership_45')), description: localized($r('app.string.settings_huawei_account_free_trial_and_subscription_46')) }] },
  { title: localized($r('app.string.settings_connections_47')), items: [
    { category: 'connections', icon: 'server', title: localized($r('app.string.settings_ssh_connections_48')), description: localized($r('app.string.settings_remote_machines_and_connection_methods_49')) },
    { category: 'credentials', icon: 'shield', title: localized($r('app.string.settings_keys_passwords_50')), description: localized($r('app.string.settings_securely_save_and_reuse_ssh_credentials_51')) }
  ] },
  { title: 'Agent', items: [
    { category: 'accounts', icon: 'agent', title: localized($r('app.string.settings_model_services_52')), description: localized($r('app.string.settings_api_keys_and_chatgpt_authorization_53')) },
    { category: 'agents', icon: 'file', title: 'AGENTS.md', description: localized($r('app.string.settings_manage_general_instructions_for_this_device_and_ssh_machines_54')) },
    { category: 'mcp', icon: 'settings', title: localized($r('app.string.settings_mcp_services_55')), description: localized($r('app.string.settings_connect_external_tools_for_on_demand_discovery_and_use_56')) },
    { category: 'plugins', icon: 'settings', title: localized($r('app.string.settings_plugins_57')), description: localized($r('app.string.settings_network_acceleration_and_optional_extensions_58')) }
  ] },
  { title: localized($r('app.string.settings_application_group')), items: [
    { category: 'general', icon: 'settings', title: localized($r('app.string.settings_general_preferences')), description: localized($r('app.string.settings_general_preferences_description')) },
    { category: 'terminal', icon: 'palette', title: localized($r('app.string.settings_app_appearance_60')), description: localized($r('app.string.settings_theme_interface_scale_and_terminal_fonts_61')) },
    { category: 'task-cards', icon: 'layout', title: localized($r('app.string.settings_task_cards_62')), description: localized($r('app.string.settings_view_session_progress_on_your_home_screen_63')) }
  ] },
  { title: localized($r('app.string.settings_help_support_64')), items: [
    { category: 'feedback', icon: 'chat', title: localized($r('app.string.settings_feedback_complaints_65')), description: localized($r('app.string.settings_issues_complaints_and_personal_information_requests_66')) }
  ] }
]; }
