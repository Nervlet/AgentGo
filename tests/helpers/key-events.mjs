export const KeyCode = {"KEYCODE_N": 2030, "KEYCODE_K": 2027, "KEYCODE_B": 2018, "KEYCODE_E": 2021, "KEYCODE_C": 2019, "KEYCODE_L": 2028, "KEYCODE_TAB": 2049, "KEYCODE_ENTER": 2054, "KEYCODE_NUMPAD_ENTER": 2119, "KEYCODE_DPAD_UP": 2012, "KEYCODE_DPAD_DOWN": 2013, "KEYCODE_CTRL_LEFT": 2072, "KEYCODE_CTRL_RIGHT": 2073, "KEYCODE_SHIFT_LEFT": 2047, "KEYCODE_ESCAPE": 2070, "KEYCODE_COMMA": 2043, "KEYCODE_GRAVE": 2056};
export const KeyType = { Down: 0, Up: 1 };
export function keyEvent(keyCode, modifiers = [], type = KeyType.Down, metaKey = 0) {
  return { keyCode, type, metaKey, getModifierKeyState: keys => keys.every(key => modifiers.includes(key)) };
}
