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

export const TERMINAL_FONT_CHOICES: TerminalFontChoice[] = [
  { id: 'jetbrains-mono', label: 'JetBrains Mono', description: '清晰易读 · Nerd Font Mono',
    webFamily: 'Nervlet JetBrains Mono NF', previewFamily: 'NervletJetBrainsMonoPreview', previewBoldFamily: 'NervletJetBrainsMonoBoldPreview',
    rawfileRegular: 'terminal/fonts/JetBrainsMonoNerdFontMono-Regular.ttf', rawfileBold: 'terminal/fonts/JetBrainsMonoNerdFontMono-Bold.ttf' },
  { id: 'fira-code', label: 'Fira Code', description: '圆润紧凑 · Nerd Font Mono',
    webFamily: 'Nervlet Fira Code NF', previewFamily: 'NervletFiraCodePreview', previewBoldFamily: 'NervletFiraCodeBoldPreview',
    rawfileRegular: 'terminal/fonts/FiraCodeNerdFontMono-Regular.ttf', rawfileBold: 'terminal/fonts/FiraCodeNerdFontMono-Bold.ttf' },
  { id: 'hack', label: 'Hack', description: '经典等宽 · Nerd Font Mono',
    webFamily: 'Nervlet Hack NF', previewFamily: 'NervletHackPreview', previewBoldFamily: 'NervletHackBoldPreview',
    rawfileRegular: 'terminal/fonts/HackNerdFontMono-Regular.ttf', rawfileBold: 'terminal/fonts/HackNerdFontMono-Bold.ttf' },
  { id: 'system-mono', label: '系统等宽', description: '使用系统字体 · 不含 Nerd 图标',
    webFamily: 'Noto Sans Mono', previewFamily: 'Noto Sans Mono', previewBoldFamily: 'Noto Sans Mono', rawfileRegular: '', rawfileBold: '' }
];

export function terminalFontChoice(id: string): TerminalFontChoice {
  return TERMINAL_FONT_CHOICES.find((choice: TerminalFontChoice) => choice.id === id) ?? TERMINAL_FONT_CHOICES[0];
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
