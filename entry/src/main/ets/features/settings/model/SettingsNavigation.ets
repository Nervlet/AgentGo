export type SettingsPageRoute = 'overview' | 'connections' | 'host' | 'credentials' | 'accounts' | 'agents' | 'plugins' | 'plugin-proxy' | 'terminal' | 'feedback';
export type SettingsCategory = 'connections' | 'credentials' | 'accounts' | 'agents' | 'plugins' | 'terminal' | 'feedback';

export function settingsUseSplit(width: number): boolean {
  return Number.isFinite(width) && width >= 600;
}

export function settingsSidebarWidth(width: number): number {
  return settingsUseSplit(width) ? Math.max(176, Math.min(208, Math.round(width * 0.20))) : 0;
}

export function settingsCategory(pages: SettingsPageRoute[]): SettingsCategory {
  const page = pages[pages.length - 1];
  if (page === 'plugin-proxy') return 'plugins';
  if (page === 'accounts' || page === 'agents' || page === 'plugins' || page === 'credentials' || page === 'terminal' || page === 'feedback') return page;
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
  return (page === 'connections' || page === 'credentials' || page === 'accounts' || page === 'agents' || page === 'plugins' || page === 'terminal' || page === 'feedback') && (pages.length === 1 || pages[pages.length - 2] === 'overview');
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
