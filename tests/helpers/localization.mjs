import { readdirSync, readFileSync } from 'node:fs';

const root = new URL('../../entry/src/main/resources/', import.meta.url);
const catalogs = new Map();
function catalog(locale) {
  const folder = locale.startsWith('zh') ? 'zh_CN' : 'base';
  if (catalogs.has(folder)) return catalogs.get(folder);
  const strings = new Map(), plurals = new Map();
  for (const file of readdirSync(new URL(folder + '/element/', root)).filter(name => name.endsWith('.json'))) {
    const data = JSON.parse(readFileSync(new URL(folder + '/element/' + file, root), 'utf8'));
    for (const entry of data.string ?? []) strings.set(entry.name, entry.value);
    for (const entry of data.plural ?? []) plurals.set(entry.name, entry.value);
  }
  const result = { strings, plurals }; catalogs.set(folder, result); return result;
}
function format(template, args) {
  let next = 0;
  return template.replace(/%%|%(?:(\d+)\$)?([dsf])/g, (token, position) => {
    if (token === '%%') return '%';
    const index = position ? Number(position) - 1 : next++;
    if (index >= args.length) throw new Error('Missing localization argument: ' + token + ' in ' + template);
    return String(args[index]);
  });
}
/** Only native resource resolution is mocked. Strings and plural forms come from production resources. */
export function localizationHarness(state = { language: 'zh-CN' }) {
  const resource = (name, ...args) => ({ id: name, params: [name, ...args] });
  const key = value => (typeof value === 'string' ? value : value.id).split('.').at(-1);
  const localized = (value, ...args) => {
    const template = catalog(state.language).strings.get(key(value)) ?? catalog('en').strings.get(key(value));
    if (template === undefined) throw new Error('Missing native string resource: ' + key(value));
    return format(template, args.length ? args : value.params?.slice(1) ?? []);
  };
  const localizedQuantity = (value, quantity, ...args) => {
    const forms = catalog(state.language).plurals.get(key(value));
    if (!forms) throw new Error('Missing native plural resource: ' + key(value));
    const category = new Intl.PluralRules(state.language).select(quantity);
    const template = forms.find(form => form.quantity === category)?.value ?? forms.find(form => form.quantity === 'other')?.value;
    return format(template, args.length ? args : [quantity]);
  };
  return { resource, localization: { localized, localizedQuantity, localizationLocale: () => state.language },
    kit: { intl: { DateTimeFormat: Intl.DateTimeFormat, NumberFormat: Intl.NumberFormat, Collator: Intl.Collator },
      i18n: { System: { getSystemLanguage: () => state.language, getSystemLocale: () => state.language } } } };
}
/** Simplified Chinese UI copy by resource name, so assertions follow copy changes. */
export function zh(name, ...args) {
  const template = catalog('zh').strings.get(name);
  if (template === undefined) throw new Error('Missing native string resource: ' + name);
  return format(template, args);
}
