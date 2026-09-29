import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs/promises';
import {VERSION} from '../src/daemon.mjs';
import {VERSION as PACKAGE_VERSION, validateLock} from '../../../scripts/prepare-agent-runtime.mjs';
test('daemon and packaged release versions are synchronized for the idle upgrade gate',async()=>{
 const pkg=JSON.parse(await fs.readFile(new URL('../package.json',import.meta.url),'utf8'));
 const lock=JSON.parse(await fs.readFile(new URL('../package-lock.json',import.meta.url),'utf8'));
 assert.equal(VERSION,'0.1.22');assert.equal(PACKAGE_VERSION,VERSION);assert.equal(pkg.version,VERSION);
 assert.equal(lock.version,VERSION);assert.equal(lock.packages[''].version,VERSION);assert.equal(validateLock(pkg,lock),'0.87.0');
});
