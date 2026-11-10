import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

// Ratchet for ArkTS line length: lines over MAX_LINE characters may only decrease per file (no ArkTS
// formatter wraps them automatically). Run with --update after shortening lines to lower the baseline.
export const MAX_LINE = 160;
const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
const sources = path.join(root, 'entry/src/main/ets');
const baselineFile = path.join(root, 'scripts/line-length-baseline.json');
function files(directory) {
  return fs.readdirSync(directory, { withFileTypes: true }).flatMap(entry => {
    const file = path.join(directory, entry.name);
    return entry.isDirectory() ? files(file) : file.endsWith('.ets') ? [file] : [];
  });
}
export function countLongLines(source) { return source.split('\n').filter(line => line.length > MAX_LINE).length; }
export function compareLongLines(current, baseline) {
  return Object.entries(current).filter(([file, count]) => count > (baseline[file] ?? 0))
    .map(([file, count]) => `${file}: ${baseline[file] ?? 0} -> ${count}`);
}
export function scanLongLines() {
  const result = {};
  for (const file of files(sources).sort()) {
    const count = countLongLines(fs.readFileSync(file, 'utf8'));
    if (count) result[path.relative(root, file)] = count;
  }
  return result;
}
export function lineLengthBaseline() { return fs.existsSync(baselineFile) ? JSON.parse(fs.readFileSync(baselineFile, 'utf8')) : {}; }
const total = report => Object.values(report).reduce((sum, count) => sum + count, 0);
if (process.argv[1] && fileURLToPath(import.meta.url) === path.resolve(process.argv[1])) {
  const current = scanLongLines();
  if (process.argv.includes('--update')) {
    fs.writeFileSync(baselineFile, JSON.stringify(current, null, 2) + '\n');
    console.log(`Line length baseline updated: ${total(current)} lines over ${MAX_LINE}.`);
  } else {
    const failures = compareLongLines(current, lineLengthBaseline());
    if (failures.length) {
      console.error(`Lines over ${MAX_LINE} characters increased; wrap the new code:\n  ` + failures.join('\n  '));
      process.exit(1);
    }
    console.log(`Line length validated: ${total(current)} lines over ${MAX_LINE} (baseline ${total(lineLengthBaseline())}).`);
  }
}
