import { KeyCode } from '@kit.InputKit';

export type KeyboardScope = '' | 'composer' | 'side-composer' | 'terminal' | 'editor' | 'switcher';
export type AppShortcut = '' | 'new' | 'global' | 'switch' | 'sidebar' | 'files' | 'terminal' | 'settings' | 'escape';

/** Only the current focus owner may release its scope; late blur events must not clear a newer focus. */
export class AppKeyboardFocus {
  private static sequence: number = 0;
  private static owner: number = 0;
  private static current: KeyboardScope = '';
  private static terminalZoom?: (action: string) => void;
  static nextOwner(): number { return ++AppKeyboardFocus.sequence; }
  static scope(): KeyboardScope { return AppKeyboardFocus.current; }
  static claim(owner: number, scope: KeyboardScope, zoom?: (action: string) => void): void {
    AppKeyboardFocus.owner = owner;
    AppKeyboardFocus.current = scope;
    AppKeyboardFocus.terminalZoom = scope === 'terminal' ? zoom : undefined;
  }
  static zoomTerminal(action: string): boolean {
    if (AppKeyboardFocus.current !== 'terminal') return false;
    AppKeyboardFocus.terminalZoom?.(action);
    return true;
  }
  static release(owner: number): void {
    if (AppKeyboardFocus.owner !== owner) return;
    AppKeyboardFocus.owner = 0; AppKeyboardFocus.current = ''; AppKeyboardFocus.terminalZoom = undefined;
  }
}

export class ShortcutKeyLatch {
  private held: Set<number> = new Set<number>();
  has(code: number): boolean { return this.held.has(code); }
  press(code: number): boolean { if (this.held.has(code)) return false; this.held.add(code); return true; }
  release(code: number): boolean { return this.held.delete(code); }
  clear(): void { this.held.clear(); }
}

export function plainEscape(event: KeyEvent): boolean {
  return event.keyCode === KeyCode.KEYCODE_ESCAPE && !event.metaKey &&
    !event.getModifierKeyState?.(['Ctrl']) && !event.getModifierKeyState?.(['Alt']) && !event.getModifierKeyState?.(['Shift']);
}

export function acceptSuggestionShortcut(event: KeyEvent): boolean {
  return event.keyCode === KeyCode.KEYCODE_TAB && !event.metaKey && !event.getModifierKeyState?.(['Ctrl']) &&
    !event.getModifierKeyState?.(['Alt']) && !event.getModifierKeyState?.(['Shift']);
}

export function submitShortcut(event: KeyEvent): boolean {
  return (event.keyCode === KeyCode.KEYCODE_ENTER || event.keyCode === KeyCode.KEYCODE_NUMPAD_ENTER) &&
    !!event.getModifierKeyState?.(['Ctrl']) && !event.getModifierKeyState?.(['Alt']) &&
    !event.getModifierKeyState?.(['Shift']) && !event.metaKey;
}

export function appShortcut(event: KeyEvent, scope: KeyboardScope): AppShortcut {
  if (plainEscape(event)) return 'escape';
  if (!event.getModifierKeyState?.(['Ctrl']) || event.getModifierKeyState?.(['Alt']) || event.metaKey) return '';
  const shift = !!event.getModifierKeyState?.(['Shift']);
  if (shift) {
    if (event.keyCode === KeyCode.KEYCODE_N) return 'global';
    if (event.keyCode === KeyCode.KEYCODE_B) return 'sidebar';
    return event.keyCode === KeyCode.KEYCODE_E ? 'files' : '';
  }
  if (event.keyCode === KeyCode.KEYCODE_GRAVE) return 'terminal';
  if (event.keyCode === KeyCode.KEYCODE_COMMA) return 'settings';
  if (scope === 'terminal' || scope === 'editor') return '';
  if (event.keyCode === KeyCode.KEYCODE_N) return 'new';
  return event.keyCode === KeyCode.KEYCODE_K ? 'switch' : '';
}

export function switcherKey(event: KeyEvent): string {
  if (event.metaKey || event.getModifierKeyState?.(['Ctrl']) || event.getModifierKeyState?.(['Alt'])) return '';
  if (event.keyCode === KeyCode.KEYCODE_DPAD_DOWN) return 'next';
  if (event.keyCode === KeyCode.KEYCODE_DPAD_UP) return 'previous';
  return event.keyCode === KeyCode.KEYCODE_ENTER || event.keyCode === KeyCode.KEYCODE_NUMPAD_ENTER ? 'choose' : '';
}
