import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs/promises';
import {VERSION} from '../src/daemon.mjs';
import {PI_VERSION} from '../src/dependencies.mjs';
import {VERSION as PACKAGE_VERSION, validateLock} from '../../../scripts/prepare-agent-runtime.mjs';
test('daemon and packaged release versions are synchronized for the idle upgrade gate',async()=>{
 const pkg=JSON.parse(await fs.readFile(new URL('../package.json',import.meta.url),'utf8'));
 const lock=JSON.parse(await fs.readFile(new URL('../package-lock.json',import.meta.url),'utf8'));
 assert.equal(VERSION,'0.1.36');assert.equal(PACKAGE_VERSION,VERSION);assert.equal(pkg.version,VERSION);
 assert.equal(lock.version,VERSION);assert.equal(lock.packages[''].version,VERSION);assert.equal(validateLock(pkg,lock),PI_VERSION);
 assert.equal(PI_VERSION,'1.5.2');
 for (const name of ['@earendil-works/pi-ai','@earendil-works/pi-coding-agent']) {
  assert.equal(pkg.dependencies[name],PI_VERSION);
  assert.equal(lock.packages[''].dependencies[name],PI_VERSION);
 }
 for (const [location,entry] of Object.entries(lock.packages)) {
  if (/node_modules\/@earendil-works\/(pi-[^/]+|chord)$/.test(location)) assert.equal(entry.version,PI_VERSION,location);
 }
 const plugin=JSON.parse(await fs.readFile(new URL('../../../plugins/packages/network-proxy/package.json',import.meta.url),'utf8'));
 assert.equal(plugin.peerDependencies['@earendil-works/pi-coding-agent'],PI_VERSION);
});
