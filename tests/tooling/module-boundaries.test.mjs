import { test } from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs/promises';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const root = fileURLToPath(new URL('../../entry/src/main/ets/', import.meta.url));
async function sources(directory) {
  const entries = await fs.readdir(directory, { withFileTypes: true });
  const nested = await Promise.all(entries.map(entry => {
    const target = path.join(directory, entry.name);
    return entry.isDirectory() ? sources(target) : entry.name.endsWith('.ets') ? [target] : [];
  }));
  return nested.flat();
}

test('core modules never import pages, feature UI, or application composition', async () => {
  const violations = [];
  for (const file of await sources(path.join(root, 'core'))) {
    const source = await fs.readFile(file, 'utf8');
    for (const match of source.matchAll(/(?:from\s*|import\s*)['"]([^'"]+)['"]/g)) {
      if (!match[1].startsWith('.')) continue;
      const target = path.relative(root, path.resolve(path.dirname(file), match[1]));
      if (/^(features|pages|app)[/\\]/.test(target)) {
        violations.push(`${path.relative(root, file)} -> ${target}`);
      }
    }
  }
  assert.deepEqual(violations, [], 'Put shared capabilities in core and wire UI adapters in app');
});
