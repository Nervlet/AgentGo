/** Translate one deliberate Ctrl chord, never an IME composition or a pasted command. */
export function controlInput(data) {
  if (typeof data !== 'string' || data.length !== 1 || data.charCodeAt(0) > 0x7f) return data;
  if (data === '?') return '\x7f';
  if (data === ' ' || data === '@') return '\x00';
  if (data === '/' || data === '-') return '\x1f';
  const code = data.toUpperCase().charCodeAt(0);
  return code >= 0x40 && code <= 0x5f ? String.fromCharCode(code & 0x1f) : data;
}

/** Alt/Meta prefixes one ASCII chord, never IME text, paste or an already encoded key sequence. */
export function altInput(data) {
  return typeof data === 'string' && data.length === 1 && data.charCodeAt(0) <= 0x7f ? '\x1b' + data : data;
}

/** Use the terminal's current cursor mode and standard xterm modifier parameters for TUIs. */
export function terminalKeySequence(key, applicationCursor = false, control = false, alt = false) {
  const modifier = 1 + (control ? 4 : 0) + (alt ? 2 : 0);
  const cursor = { '↑': 'A', '↓': 'B', '→': 'C', '←': 'D', Home: 'H', End: 'F' }[key];
  if (typeof cursor === 'string') return modifier > 1 ? '\x1b[1;' + modifier + cursor : '\x1b' + (applicationCursor ? 'O' : '[') + cursor;
  if (key === 'Esc') return alt ? '\x1b\x1b' : '\x1b';
  if (key === 'Tab') return alt ? '\x1b\t' : '\t';
  const numbered = { PgUp: 5, PgDn: 6, F5: 15, F6: 17, F7: 18, F8: 19, F9: 20, F10: 21, F11: 23, F12: 24 }[key];
  if (typeof numbered === 'number') return '\x1b[' + numbered + (modifier > 1 ? ';' + modifier : '') + '~';
  const functionKey = { F1: 'P', F2: 'Q', F3: 'R', F4: 'S' }[key];
  if (typeof functionKey === 'string') return '\x1b' + (modifier > 1 ? '[1;' + modifier : 'O') + functionKey;
  if (typeof key === 'string' && key.length === 1) {
    const data = control ? controlInput(key) : key;
    return alt ? altInput(data) : data;
  }
  return undefined;
}
