import { localized } from '../../shared/i18n/Localization';
export type TerminalFontId = 'jetbrains-mono' | 'fira-code' | 'hack' | 'system-mono';

export interface TerminalPreferences {
  fontId: TerminalFontId;
  fontSize: number;
}

export interface TerminalFontChoice {
  id: TerminalFontId;
  label: string;
  description: string;
  webFamily: string;
  previewFamily: string;
  previewBoldFamily: string;
  rawfileRegular: string;
  rawfileBold: string;
}

export const MIN_TERMINAL_FONT_SIZE: number = 8;
export const MAX_TERMINAL_FONT_SIZE: number = 22;

export function terminalFontChoices(): TerminalFontChoice[] { return [
  { id: 'jetbrains-mono', label: 'JetBrains Mono', description: localized($r('app.string.settings_core_clear_and_readable_nerd_font_mono_3')),
    webFamily: 'Nervlet JetBrains Mono NF', previewFamily: 'NervletJetBrainsMonoPreview', previewBoldFamily: 'NervletJetBrainsMonoBoldPreview',
    rawfileRegular: 'terminal/fonts/JetBrainsMonoNerdFontMono-Regular.ttf', rawfileBold: 'terminal/fonts/JetBrainsMonoNerdFontMono-Bold.ttf' },
  { id: 'fira-code', label: 'Fira Code', description: localized($r('app.string.settings_core_rounded_and_compact_nerd_font_mono_4')),
    webFamily: 'Nervlet Fira Code NF', previewFamily: 'NervletFiraCodePreview', previewBoldFamily: 'NervletFiraCodeBoldPreview',
    rawfileRegular: 'terminal/fonts/FiraCodeNerdFontMono-Regular.ttf', rawfileBold: 'terminal/fonts/FiraCodeNerdFontMono-Bold.ttf' },
  { id: 'hack', label: 'Hack', description: localized($r('app.string.settings_core_classic_monospace_nerd_font_mono_5')),
    webFamily: 'Nervlet Hack NF', previewFamily: 'NervletHackPreview', previewBoldFamily: 'NervletHackBoldPreview',
    rawfileRegular: 'terminal/fonts/HackNerdFontMono-Regular.ttf', rawfileBold: 'terminal/fonts/HackNerdFontMono-Bold.ttf' },
  { id: 'system-mono', label: localized($r('app.string.settings_core_system_monospace_6')), description: localized($r('app.string.settings_core_system_font_no_nerd_icons_7')),
    webFamily: 'Noto Sans Mono', previewFamily: 'Noto Sans Mono', previewBoldFamily: 'Noto Sans Mono', rawfileRegular: '', rawfileBold: '' }
]; }

export function terminalFontChoice(id: string): TerminalFontChoice {
  const choices = terminalFontChoices();
  return choices.find((choice: TerminalFontChoice) => choice.id === id) ?? choices[0];
}

export function validTerminalPreferences(value: TerminalPreferences): boolean {
  return !!value && (value.fontId === 'jetbrains-mono' || value.fontId === 'fira-code' || value.fontId === 'hack' || value.fontId === 'system-mono') &&
    Number.isInteger(value.fontSize) && value.fontSize >= MIN_TERMINAL_FONT_SIZE && value.fontSize <= MAX_TERMINAL_FONT_SIZE;
}

/** Pinch scale is relative to gesture start, not the last frame's rounded size. */
export function scaledTerminalFontSize(start: number, scale: number): number {
  const base = Number.isFinite(start) ? Math.max(MIN_TERMINAL_FONT_SIZE, Math.min(MAX_TERMINAL_FONT_SIZE, Math.round(start))) : 14;
  if (!Number.isFinite(scale) || scale <= 0) return base;
  return Math.max(MIN_TERMINAL_FONT_SIZE, Math.min(MAX_TERMINAL_FONT_SIZE, Math.round(base * scale)));
}

export function copyTerminalPreferences(value: TerminalPreferences): TerminalPreferences {
  return { fontId: value.fontId, fontSize: value.fontSize };
}

export function defaultTerminalPreferences(): TerminalPreferences {
  return { fontId: 'jetbrains-mono', fontSize: 14 };
}
