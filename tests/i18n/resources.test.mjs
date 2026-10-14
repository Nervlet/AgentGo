import assert from 'node:assert/strict';
import { test } from 'node:test';
import { validateCatalogs, validateLocalization } from '../../scripts/check-localization.mjs';

const catalogs = () => ({
  base: new Map([['string.example', ['Close %1$s?']], ['plural.count', ['%1$d task', '%1$d tasks']]]),
  en_US: new Map([['string.example', ['Close %1$s?']], ['plural.count', ['%1$d task', '%1$d tasks']]]),
  zh_CN: new Map([['string.example', ['关闭 %1$s？']], ['plural.count', ['%1$d 项任务']]])
});
test('all shipped locale resources, native references and extracted UI strings pass the release guard', () => {
  const result = validateLocalization();
  assert.equal(result.locales, 3); assert.ok(result.resources > 0);
});
test('missing translations are rejected before packaging', () => {
  const values = catalogs(); values.zh_CN.delete('string.example');
  assert.throws(() => validateCatalogs(values), /missing resource string.example/);
});
test('variable types and counts cannot drift between translations or plural forms', () => {
  const values = catalogs(); values.zh_CN.set('string.example', ['关闭 %1$d？']);
  assert.throws(() => validateCatalogs(values), /placeholder mismatch/);
  const plurals = catalogs(); plurals.en_US.set('plural.count', ['%1$d task', 'tasks']);
  assert.throws(() => validateCatalogs(plurals), /placeholder mismatch/);
});
test('English fallback cannot silently retain untranslated Chinese, while Chinese may have one plural form', () => {
  validateCatalogs(catalogs());
  const values = catalogs(); values.base.set('string.example', ['关闭 %1$s？']);
  assert.throws(() => validateCatalogs(values), /untranslated Chinese/);
});
test('unknown keys and empty translations fail validation', () => {
  const values = catalogs(); values.en_US.set('string.orphan', ['Orphan']);
  assert.throws(() => validateCatalogs(values), /unexpected resource/);
  const blank = catalogs(); blank.zh_CN.set('string.empty', ['']); blank.base.set('string.empty', ['Value']); blank.en_US.set('string.empty', ['Value']);
  assert.throws(() => validateCatalogs(blank), /empty translation/);
});

test('unnumbered printf-style placeholders are rejected instead of silently comparing empty signatures', () => {
  const values = catalogs(); values.base.set('string.example', ['Close %s?']); values.zh_CN.set('string.example', ['关闭 %d？']);
  assert.throws(() => validateCatalogs(values), /positional resource placeholders/);
});
