import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

// Ratchet for UI design tokens: raw type sizes, corner radii and color literals in ArkUI code may
// only decrease. Use ComponentMetrics and semantic color resources instead; run with --update after
// removing literals to lower the recorded baseline.
const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
const sources = ['entry/src/main/ets/features', 'entry/src/main/ets/pages', 'entry/src/main/ets/shared/components'];
const baselineFile = path.join(root, 'scripts/design-token-baseline.json');
const rules = {
  fontSize: /\.fontSize\(\s*\d+(?:\.\d+)?\s*\)/g,
  borderRadius: /\.borderRadius\(\s*(?:[1-9]\d*(?:\.\d+)?|0\.\d+)\s*\)/g,
  // Default values of the user-selected accent come from app storage, not from the palette.
  color: /'#[0-9A-Fa-f]{6}(?:[0-9A-Fa-f]{2})?'/g
};
function files(directory) {
  return fs.readdirSync(directory, { withFileTypes: true }).flatMap(entry => {
    const file = path.join(directory, entry.name);
    return entry.isDirectory() ? files(file) : file.endsWith('.ets') ? [file] : [];
  });
}
export function countTokens(source) {
  const lines = source.split('\n').filter(line => !/@StorageProp\('appAccent/.test(line));
  const text = lines.join('\n');
  const counts = {};
  for (const [rule, pattern] of Object.entries(rules)) {
    const found = text.match(pattern)?.length ?? 0;
    if (found) counts[rule] = found;
  }
  return counts;
}
export function compareTokens(current, baseline) {
  const failures = [];
  for (const [file, counts] of Object.entries(current)) {
    for (const [rule, count] of Object.entries(counts)) {
      const allowed = baseline[file]?.[rule] ?? 0;
      if (count > allowed) failures.push(`${file}: ${rule} literals ${allowed} -> ${count}`);
    }
  }
  return failures;
}
function scan() {
  const result = {};
  for (const directory of sources) {
    for (const file of files(path.join(root, directory))) {
      const counts = countTokens(fs.readFileSync(file, 'utf8'));
      if (Object.keys(counts).length) result[path.relative(root, file)] = counts;
    }
  }
  return Object.fromEntries(Object.entries(result).sort(([a], [b]) => a.localeCompare(b)));
}
function totals(report) {
  const sum = {};
  for (const counts of Object.values(report)) for (const [rule, count] of Object.entries(counts)) sum[rule] = (sum[rule] ?? 0) + count;
  return Object.entries(sum).map(([rule, count]) => `${rule} ${count}`).join(', ') || 'none';
}
if (process.argv[1] && fileURLToPath(import.meta.url) === path.resolve(process.argv[1])) {
  const current = scan();
  if (process.argv.includes('--update')) {
    fs.writeFileSync(baselineFile, JSON.stringify(current, null, 2) + '\n');
    console.log(`Design token baseline updated: ${totals(current)}.`);
  } else {
    const baseline = fs.existsSync(baselineFile) ? JSON.parse(fs.readFileSync(baselineFile, 'utf8')) : {};
    const failures = compareTokens(current, baseline);
    if (failures.length) {
      console.error('Raw design values increased; use ComponentMetrics and color resources:\n  ' + failures.join('\n  '));
      process.exit(1);
    }
    console.log(`Design tokens validated: ${totals(current)} (baseline ${totals(baseline)}).`);
  }
}
