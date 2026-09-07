export type SettingsPageRoute = 'overview' | 'connections' | 'host';

// Page navigation is independent from temporary workbench overlays.
export function openSettingsPage(pages: SettingsPageRoute[], target: SettingsPageRoute): SettingsPageRoute[] {
  const existing = pages.indexOf(target);
  return existing < 0 ? pages.concat([target]) : pages.slice(0, existing + 1);
}

export function backSettingsPage(pages: SettingsPageRoute[]): SettingsPageRoute[] {
  return pages.slice(0, -1);
}
