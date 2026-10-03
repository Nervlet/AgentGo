export type AppTheme = 'system' | 'light' | 'dark';
export type AppAccent = 'blue' | 'green' | 'violet';
export interface AppAppearance {
  theme: AppTheme;
  accent: AppAccent;
  fontSize: number;
}
export const MIN_APP_FONT_SIZE: number = 12;
export const MAX_APP_FONT_SIZE: number = 20;

export function defaultAppAppearance(): AppAppearance { return { theme: 'system', accent: 'blue', fontSize: 14 }; }
export function copyAppAppearance(value: AppAppearance): AppAppearance {
  return { theme: value.theme, accent: value.accent, fontSize: value.fontSize };
}
export function validAppAppearance(value: AppAppearance): boolean {
  return !!value && (value.theme === 'system' || value.theme === 'light' || value.theme === 'dark') &&
    (value.accent === 'blue' || value.accent === 'green' || value.accent === 'violet') &&
    Number.isInteger(value.fontSize) && value.fontSize >= MIN_APP_FONT_SIZE && value.fontSize <= MAX_APP_FONT_SIZE;
}
export function appAccentColor(accent: AppAccent, dark: boolean): string {
  if (accent === 'green') return dark ? '#42C49A' : '#168363';
  if (accent === 'violet') return dark ? '#B197FC' : '#7754CF';
  return dark ? '#83A7FF' : '#355ADB';
}
export function appAccentBackground(accent: AppAccent, dark: boolean): string {
  if (accent === 'green') return dark ? '#173C33' : '#E5F4ED';
  if (accent === 'violet') return dark ? '#322944' : '#EFEAFB';
  return dark ? '#26334D' : '#E9EEFC';
}
