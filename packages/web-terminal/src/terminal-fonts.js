export const DEFAULT_TERMINAL_APPEARANCE = Object.freeze({ fontId: 'jetbrains-mono', fontSize: 14 });
export const SYSTEM_MONO_FAMILY = '"Noto Sans Mono", monospace';
export const TERMINAL_FONTS = Object.freeze({
  'jetbrains-mono': Object.freeze({ family: 'Nervlet JetBrains Mono NF', file: 'JetBrainsMonoNerdFontMono' }),
  'fira-code': Object.freeze({ family: 'Nervlet Fira Code NF', file: 'FiraCodeNerdFontMono' }),
  hack: Object.freeze({ family: 'Nervlet Hack NF', file: 'HackNerdFontMono' }),
  'system-mono': Object.freeze({ family: '', file: '' })
});

export function normalizeTerminalAppearance(value, previous = DEFAULT_TERMINAL_APPEARANCE) {
  const input = value && typeof value === 'object' && !Array.isArray(value) ? value : {};
  return {
    fontId: Object.hasOwn(TERMINAL_FONTS, input.fontId) ? input.fontId : previous.fontId,
    fontSize: typeof input.fontSize === 'number' && Number.isFinite(input.fontSize)
      ? Math.max(12, Math.min(22, Math.round(input.fontSize))) : previous.fontSize
  };
}

export function readTerminalAppearance(bridge) {
  try {
    const value = bridge?.getTerminalAppearance?.();
    return normalizeTerminalAppearance(typeof value === 'string' ? JSON.parse(value) : value);
  } catch { return { ...DEFAULT_TERMINAL_APPEARANCE }; }
}

// Load only the selected local family, at both real weights. No synthetic bold or network font service.
export function createTerminalFontLoader({ FontFace: FontFaceType, fonts, timeoutMs = 8000 } = {}) {
  const cache = new Map();
  const fallback = reason => ({ effectiveFontId: 'system-mono', fontFamily: SYSTEM_MONO_FAMILY, status: 'fallback', reason });
  return function loadFont(fontId) {
    if (fontId === 'system-mono') return Promise.resolve({ effectiveFontId: fontId, fontFamily: SYSTEM_MONO_FAMILY, status: 'ready' });
    if (!Object.hasOwn(TERMINAL_FONTS, fontId)) return Promise.resolve(fallback('unknown-font'));
    if (typeof FontFaceType !== 'function' || typeof fonts?.add !== 'function') return Promise.resolve(fallback('unsupported'));
    if (cache.has(fontId)) return cache.get(fontId);
    const font = TERMINAL_FONTS[fontId];
    let expired = false, timer;
    const loading = Promise.resolve().then(async () => {
      const faces = ['400', '700'].map(weight => new FontFaceType(font.family,
        'url("./fonts/' + font.file + (weight === '400' ? '-Regular.ttf' : '-Bold.ttf') + '")',
        { style: 'normal', weight }));
      await Promise.all(faces.map(face => face.load()));
      if (expired) return fallback('timeout');
      // A failed bold face must not register a partially loaded selected family.
      for (const face of faces) fonts.add(face);
      return { effectiveFontId: fontId, fontFamily: '"' + font.family + '", ' + SYSTEM_MONO_FAMILY, status: 'ready' };
    }).catch(() => fallback('load-failed'));
    const timeout = new Promise(resolve => { timer = setTimeout(() => { expired = true; resolve(fallback('timeout')); }, timeoutMs); });
    const result = Promise.race([loading, timeout]).then(state => {
      clearTimeout(timer);
      if (state.status !== 'ready') cache.delete(fontId);
      return state;
    });
    cache.set(fontId, result);
    return result;
  };
}

// A slower former selection may finish later; it must never replace the user's latest selection.
export function createTerminalAppearanceController({ initialAppearance, loadFont, apply, onStatus = () => {} }) {
  let desired = normalizeTerminalAppearance(initialAppearance), revision = 0;
  return {
    async setAppearance(value) {
      desired = normalizeTerminalAppearance(value, desired);
      const appearance = { ...desired }, current = ++revision;
      const loaded = await loadFont(appearance.fontId);
      const state = { ...appearance, ...loaded, applied: false };
      if (current !== revision) return state;
      apply({ fontFamily: loaded.fontFamily, fontSize: appearance.fontSize, fontWeight: '400', fontWeightBold: '700' });
      state.applied = true;
      onStatus(state);
      return state;
    }
  };
}
