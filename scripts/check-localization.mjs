import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
const locales = ['base', 'en_US', 'zh_CN'];
function files(directory, suffix) {
  return fs.readdirSync(directory, { withFileTypes: true }).flatMap(entry => {
    const file = path.join(directory, entry.name);
    return entry.isDirectory() ? files(file, suffix) : file.endsWith(suffix) ? [file] : [];
  });
}
function placeholders(value) {
  if (/(?:^|[^%])%(?!\d+\$)[sdf]/.test(value)) throw new Error('Use positional resource placeholders: ' + value);
  return [...value.matchAll(/%(\d+)\$([sdf])/g)].map(match => match[1] + ':' + match[2]).sort().join(',');
}
export function validateCatalogs(catalogs) {
  const reference = catalogs.base;
  for (const locale of locales) {
    const current = catalogs[locale];
    for (const [key, values] of reference) {
      if (!current.has(key)) throw new Error(`${locale}: missing resource ${key}`);
      const translated = current.get(key);
      const signature = placeholders(values[0]);
      for (const value of [...values, ...translated]) {
        if (placeholders(value) !== signature) throw new Error(`${locale}: placeholder mismatch in ${key}`);
        if (!value.trim()) throw new Error(`${locale}: empty translation for ${key}`);
      }
      if (locale !== 'zh_CN' && translated.some(value => /[\u4e00-\u9fff]/.test(value))) {
        throw new Error(`${locale}: untranslated Chinese in ${key}`);
      }
    }
    for (const key of current.keys()) if (!reference.has(key)) throw new Error(`${locale}: unexpected resource ${key}`);
  }
}
function readCatalog(directory) {
  const catalog = new Map();
  for (const file of files(directory, '.json')) {
    const data = JSON.parse(fs.readFileSync(file, 'utf8'));
    if (Object.keys(data).length !== 1) throw new Error(`Resource files must have one root member: ${file}`);
    for (const kind of ['string', 'plural']) for (const item of data[kind] ?? []) {
      const key = kind + '.' + item.name;
      if (!/^[a-zA-Z][a-zA-Z0-9_]*$/.test(item.name)) throw new Error(`Invalid resource name ${key}`);
      if (catalog.has(key)) throw new Error(`Duplicate resource ${key} in ${file}`);
      if (kind === 'plural' && !item.value.some(form => form.quantity === 'other')) throw new Error(`Missing other plural form: ${key}`);
      catalog.set(key, kind === 'string' ? [item.value] : item.value.map(form => form.value));
    }
  }
  return catalog;
}
// These are search terms, persisted discriminators, recognition patterns or language self-names.
// Exact lines keep the allowlist narrow: newly authored UI text must use native resources.
const allowedChinese = [
  /\bkeywords:/,
  /export type FeedbackSource =/,
  /FeedbackRuntime\.(?:connectionKey|observe)\(/,
  /const source = isGlobalTask\(/,
  /item\.source ===/,
  /return \['新会话', '新任务', 'SSH 终端'/,
  /task\.title === '(?:SSH 终端|新任务)'/,
  /value: '简体中文'/,
  /\.replace\(\/.*请求正文/,
  /if \(\/.*\.test\(message\)\)/
];
export function validateLocalization(project = root) {
  const resourceRoot = path.join(project, 'entry/src/main/resources');
  const catalogs = Object.fromEntries(locales.map(locale => [locale, readCatalog(path.join(resourceRoot, locale, 'element'))]));
  validateCatalogs(catalogs);
  const appScope = readCatalog(path.join(project, 'AppScope/resources/base/element'));
  const known = new Set([...catalogs.base.keys(), ...appScope.keys()]);
  for (const file of files(path.join(project, 'entry/src/main/ets'), '.ets')) {
    const source = fs.readFileSync(file, 'utf8');
    for (const match of source.matchAll(/\$r\(['"]app\.((?:string|plural)\.[a-zA-Z0-9_]+)['"]/g)) {
      if (!known.has(match[1])) throw new Error(`Missing resource ${match[1]} referenced by ${file}`);
    }
    const lines = source.split('\n');
    lines.forEach((line, index) => {
      if (!/[\u4e00-\u9fff]/.test(line) || /^\s*(?:\/\/|\*|\/\*)/.test(line)) return;
      const protocolLiteral = path.relative(project, file) === 'entry/src/main/ets/core/agent/RemoteAgentMessages.ets' &&
        line.trimEnd().endsWith('// remote protocol literal');
      if (!protocolLiteral && !allowedChinese.some(pattern => pattern.test(line))) {
        throw new Error(`Unextracted Chinese in ${path.relative(project, file)}:${index + 1}`);
      }
    });
  }
  return { locales: locales.length, resources: catalogs.base.size };
}
if (process.argv[1] && path.resolve(process.argv[1]) === fileURLToPath(import.meta.url)) {
  const result = validateLocalization();
  console.log(`Localization validated: ${result.resources} resources, ${result.locales} locale catalogs.`);
}
