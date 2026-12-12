import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs/promises';
import os from 'node:os';
import path from 'node:path';
import { spawnSync } from 'node:child_process';
import { VERSION, SDK, sha256, parseShasums, verifyArchive, validateLock, binaryPlatform, auditDependencies,
  validateTarEntries, manifestFor, packDirectory, parseArgs, auditLifecycle, binaryMatches, prepareTargetDependencies } from '../../scripts/prepare-agent-runtime.mjs';

function lockFixture() {
  const pkg={version:VERSION,dependencies:{[SDK]:'1.0.0'}};
  return {pkg,lock:{lockfileVersion:3,packages:{'':{version:VERSION,dependencies:pkg.dependencies},
    ['node_modules/'+SDK]:{version:'1.0.0',resolved:'https://registry.npmjs.org/pi/-/pi-1.0.0.tgz',integrity:'sha512-YWJjZA=='}}}};
}
async function fixture(fn) {const dir=await fs.mkdtemp(path.join(os.tmpdir(),'nervlet-runtime-fixture-'));try{return await fn(dir);}finally{await fs.rm(dir,{recursive:true,force:true});}}
async function installedSdk(directory) {
  const sdkDir=path.join(directory,SDK);await fs.mkdir(path.join(sdkDir,'dist'),{recursive:true});
  await fs.writeFile(path.join(sdkDir,'package.json'),JSON.stringify({name:SDK,version:'1.0.0',main:'./dist/index.js'}));
  await fs.writeFile(path.join(sdkDir,'dist/index.js'),'// Test fixture only, not a Pi runtime.\n');
}
function elf(arch) {const b=Buffer.alloc(64);b.write('\x7fELF',0,'binary');b[5]=1;b.writeUInt16LE(arch==='x64'?62:183,18);return b;}
function macho(arch) {const b=Buffer.alloc(64);b.writeUInt32LE(0xfeedfacf,0);b.writeUInt32LE(arch==='arm64'?0x0100000c:0x01000007,4);return b;}

test('Node archive checks require the exact filename and detect corruption',()=>{
  const name='node-v22.23.0-darwin-arm64.tar.gz',bytes=Buffer.from('archive fixture'),digest=sha256(bytes);
  const sums=parseShasums(digest+'  '+name+'\n');verifyArchive(bytes,name,sums);
  assert.throws(()=>verifyArchive(Buffer.from('tampered'),name,sums),/mismatch/);
  assert.throws(()=>verifyArchive(bytes,'other.tar.gz',sums),/does not contain/);
  assert.throws(()=>parseShasums(digest+'  '+name+'\n'+digest+'  '+name),/duplicate/);
  assert.equal(parseShasums(digest+'  win-x64/node.exe\n').get('win-x64/node.exe'),digest);
  for(const filename of ['/root/node','../node','win-x64/../node','win-x64//node']) assert.throws(()=>parseShasums(digest+'  '+filename),/Invalid/);
});
test('lock must pin and contain the complete production SDK dependency',()=>{
  const {pkg,lock}=lockFixture();assert.equal(validateLock(pkg,lock),'1.0.0');
  assert.throws(()=>validateLock(pkg,{}),/complete/);
  const missing=structuredClone(lock);delete missing.packages['node_modules/'+SDK];assert.throws(()=>validateLock(pkg,missing),/missing/);
  const stale=structuredClone(lock);stale.packages[''].dependencies={};assert.throws(()=>validateLock(pkg,stale),/out of sync/);
  const local=structuredClone(lock);local.packages['node_modules/'+SDK].resolved='file:../sdk';assert.throws(()=>validateLock(pkg,local),/immutable HTTPS/);
  const noHash=structuredClone(lock);delete noHash.packages['node_modules/'+SDK].integrity;assert.throws(()=>validateLock(pkg,noHash),/integrity/);
  assert.throws(()=>validateLock({...pkg,version:'9.0.0'},lock),/version/);
});
test('binary headers distinguish target architecture and preserve portable Wasm',()=>{
  assert.equal(binaryPlatform(elf('x64')),'linux-x64');assert.equal(binaryPlatform(elf('arm64')),'linux-arm64');
  assert.equal(binaryPlatform(macho('arm64')),'darwin-arm64');assert.equal(binaryPlatform(macho('x64')),'darwin-x64');
  assert.equal(binaryPlatform(Buffer.from([0,97,115,109,1,0,0,0])),null);
});
test('Linux ARM64 audit accepts AArch64 native addons and rejects x64 payloads',()=>fixture(async dir=>{
  await installedSdk(dir);
  const addon=path.join(dir,'native.node');
  await fs.writeFile(addon,elf('arm64'));
  await auditDependencies(dir,'linux-arm64','1.0.0');
  await fs.writeFile(addon,elf('x64'));
  await assert.rejects(auditDependencies(dir,'linux-arm64','1.0.0'),/does not match linux-arm64/);
}));
test('OpenHarmony accepts the portable dependency tree but no foreign native addons',()=>fixture(async dir=>{
  await installedSdk(dir);
  assert.deepEqual(parseArgs(['--platforms','openharmony-arm64','--offline']).platforms,['openharmony-arm64']);
  await auditDependencies(dir,'openharmony-arm64','1.0.0');
  await fs.writeFile(path.join(dir,'linux.node'),elf('arm64'));
  await assert.rejects(auditDependencies(dir,'openharmony-arm64','1.0.0'),/does not match openharmony-arm64/);
}));
test('native dependencies cannot silently cross architectures',()=>fixture(async dir=>{
  await installedSdk(dir);await fs.writeFile(path.join(dir,'runtime.node'),macho('arm64'));
  await auditDependencies(dir,'darwin-arm64','1.0.0');
  await assert.rejects(auditDependencies(dir,'linux-x64','1.0.0'),/does not match/);
  await fs.writeFile(path.join(dir,'runtime.node'),'missing prebuilt addon');
  await assert.rejects(auditDependencies(dir,'darwin-arm64','1.0.0'),/Unrecognized native addon/);
}));
test('missing SDK builds and unreviewed install scripts block packaging',()=>fixture(async dir=>{
  await assert.rejects(auditDependencies(dir,'linux-x64','1.0.0'),/SDK is missing/);
  await installedSdk(dir);await fs.rm(path.join(dir,SDK,'dist/index.js'));
  await assert.rejects(auditDependencies(dir,'linux-x64','1.0.0'),/entrypoint is missing/);
  await installedSdk(dir);await fs.mkdir(path.join(dir,'needs-native-build'));await fs.writeFile(path.join(dir,'needs-native-build/package.json'),JSON.stringify({name:'needs-native-build',scripts:{install:'node-gyp rebuild'}}));
  await assert.rejects(auditDependencies(dir,'linux-x64','1.0.0'),/audited platform install recipe/);
}));
test('dependency metadata and symlinks cannot escape the target bundle',()=>fixture(async dir=>{
  const modules=path.join(dir,'node_modules');await installedSdk(modules);
  await fs.mkdir(path.join(modules,'mac-only'));await fs.writeFile(path.join(modules,'mac-only/package.json'),JSON.stringify({name:'mac-only',os:['darwin']}));
  await assert.rejects(auditDependencies(modules,'linux-x64','1.0.0'),/target mismatch/);
  await fs.rm(path.join(modules,'mac-only'),{recursive:true});await fs.writeFile(path.join(dir,'outside'),'not packaged');
  await fs.symlink('../outside',path.join(modules,'escape'));
  await assert.rejects(auditDependencies(modules,'linux-x64','1.0.0'),/symlink escapes/);
}));
test('archive extraction rejects traversal and unexpected archive roots',()=>{
  validateTarEntries('node-v22.23.0-darwin-arm64/\nnode-v22.23.0-darwin-arm64/bin/node\n','node-v22.23.0-darwin-arm64');
  for(const entry of ['/bin/node','other/bin/node','node-v22.23.0-darwin-arm64/../secret']) assert.throws(()=>validateTarEntries(entry,'node-v22.23.0-darwin-arm64'),/Unexpected path/);
});
test('offline mode cannot accidentally download Node archives',()=>{
  assert.throws(()=>parseArgs(['--offline']),/requires/);
  assert.throws(()=>parseArgs(['--node-archives','./archives']),/trusted official/);
  assert.throws(()=>parseArgs(['--platforms','windows-x64']),/Supported platforms/);
  assert.equal(parseArgs(['--force']).force,true);
  const args=parseArgs(['--offline','--node-archives','./archives','--shasums','./SHASUMS256.txt']);assert.equal(args.offline,true);
});
test('fixture tar has expected layout and matches manifest checksum; it is never published as runtime',()=>fixture(async dir=>{
  const bundle=path.join(dir,'bundle');await fs.mkdir(path.join(bundle,'bin'),{recursive:true});await fs.mkdir(path.join(bundle,'packages/remote/src'),{recursive:true});
  await fs.writeFile(path.join(bundle,'bin/node'),'test fixture; not a Node executable');await fs.writeFile(path.join(bundle,'packages/remote/src/cli.mjs'),'// not a production Agent');
  if(process.platform==='darwin') {
    const tagged=spawnSync('/usr/bin/xattr',['-w','com.agentgo.archive-test','local-build-metadata',path.join(bundle,'bin/node')],{encoding:'utf8'});
    assert.equal(tagged.status,0,tagged.stderr);
  }
  const archive=path.join(dir,'fixture.tar.xz'),integrity=await packDirectory(bundle,archive);
  assert.equal(integrity.sha256,sha256(await fs.readFile(archive)));assert.ok(integrity.size>0);
  const tarball=spawnSync('xz',['-dc',archive]).stdout;
  assert.equal(tarball.includes(Buffer.from('LIBARCHIVE.xattr.')),false,'host xattrs must not enter cross-platform runtime archives');
  const listing=spawnSync('/usr/bin/tar',['-tJf',archive],{encoding:'utf8'});assert.equal(listing.status,0);assert.match(listing.stdout,/^bin\/node$/m);assert.match(listing.stdout,/^packages\/remote\/src\/cli\.mjs$/m);
  const asset='remote/nervlet-remote-'+VERSION+'-darwin-arm64-'+integrity.sha256.slice(0,12)+'.tar.xz';
  const manifest=manifestFor([{platform:'darwin-arm64',asset,...integrity}]);assert.equal(manifest.format,3);assert.equal(manifest.version,VERSION);
  assert.throws(()=>manifestFor([{...manifest.targets[0],asset:'../escape.tar.xz'}]),/Invalid/);
  assert.throws(()=>manifestFor([]),/Invalid/);
}));

// These are isolated fixtures, never rawfile assets or claimed runnable Agent packages.
import { runtimeSourceDigest, validatePreparedRuntime, NODE_VERSION } from '../../scripts/prepare-agent-runtime.mjs';
async function preparedFixture(dir) {
  const remote=path.join(dir,'packages/remote'),output=path.join(dir,'assets'),builder=path.join(dir,'builder.mjs');
  await fs.mkdir(path.join(remote,'src'),{recursive:true});await fs.mkdir(path.join(remote,'skills'));await fs.mkdir(output);
  const {pkg,lock}=lockFixture();await fs.writeFile(path.join(remote,'package.json'),JSON.stringify(pkg));await fs.writeFile(path.join(remote,'package-lock.json'),JSON.stringify(lock));
  await fs.writeFile(path.join(remote,'src/cli.mjs'),'// source fixture');await fs.writeFile(builder,'// builder fixture');
  const targets=[];
  for(const platform of ['darwin-arm64','linux-x64','linux-arm64','openharmony-arm64']) {
    const bytes=Buffer.from('isolated '+platform+' fixture'),name='nervlet-remote-'+VERSION+'-'+platform+'-'+sha256(bytes).slice(0,12)+'.tar.xz';await fs.writeFile(path.join(output,name),bytes);
    targets.push({platform,asset:'remote/'+name,sha256:sha256(bytes),size:bytes.length});
  }
  const manifest={...manifestFor(targets),sourceSha256:await runtimeSourceDigest(remote,builder),nodeVersion:NODE_VERSION,sdkVersion:'1.0.0'};
  await fs.writeFile(path.join(output,'manifest.json'),JSON.stringify(manifest));return {remote,output,builderPath:builder,manifest};
}
test('HAP release gate rejects missing, corrupted, incomplete and stale runtime bundles',()=>fixture(async dir=>{
  const options=await preparedFixture(dir);await validatePreparedRuntime(options);
  const platformFile=path.join(options.output,options.manifest.targets[1].asset.slice(7));const original=await fs.readFile(platformFile);
  await fs.writeFile(platformFile,'corrupted');await assert.rejects(validatePreparedRuntime(options),/校验失败/);await fs.writeFile(platformFile,original);
  await fs.writeFile(path.join(options.remote,'src/cli.mjs'),'// source changed');await assert.rejects(validatePreparedRuntime(options),/陈旧/);
  await fs.writeFile(path.join(options.remote,'src/cli.mjs'),'// source fixture');await fs.rm(platformFile);await assert.rejects(validatePreparedRuntime(options),/资源缺失/);
}));
test('release source fingerprint tracks builder and lockfile changes, not timestamps',()=>fixture(async dir=>{
  const options=await preparedFixture(dir);const before=await runtimeSourceDigest(options.remote,options.builderPath);
  await fs.utimes(path.join(options.remote,'src/cli.mjs'),new Date(),new Date());assert.equal(await runtimeSourceDigest(options.remote,options.builderPath),before);
  await fs.writeFile(options.builderPath,'// changed build recipe');assert.notEqual(await runtimeSourceDigest(options.remote,options.builderPath),before);
  await assert.rejects(validatePreparedRuntime(options),/陈旧/);
}));
test('release gate tracks root plugins beside packages after a source directory move',()=>fixture(async dir=>{
  const plugin=path.join(dir,'plugins/packages/example/src/index.mjs');
  await fs.mkdir(path.dirname(plugin),{recursive:true});await fs.writeFile(plugin,'// plugin fixture');
  const options=await preparedFixture(dir);await validatePreparedRuntime(options);
  await fs.writeFile(plugin,'// plugin changed');
  await assert.rejects(validatePreparedRuntime(options),/陈旧/);
}));
test('editing a bundled skill or its reference invalidates the prepared runtime',()=>fixture(async dir=>{
  const options=await preparedFixture(dir);
  const skill=path.join(options.remote,'skills/example/SKILL.md'),reference=path.join(options.remote,'skills/example/references/build.md');
  await fs.mkdir(path.dirname(reference),{recursive:true});
  await fs.writeFile(skill,'---\nname: example\ndescription: Build an example app\n---\nRead references/build.md.');
  await fs.writeFile(reference,'Build instructions');
  await assert.rejects(validatePreparedRuntime(options),/陈旧/);
  const before=await runtimeSourceDigest(options.remote,options.builderPath);
  await fs.writeFile(reference,'Updated build instructions');
  assert.notEqual(await runtimeSourceDigest(options.remote,options.builderPath),before);
}));
test('full HAP gate requires all supported targets and preserves explicit runtime metadata',()=>fixture(async dir=>{
  const options=await preparedFixture(dir);const one={...options.manifest,...manifestFor([options.manifest.targets[0]])};await fs.writeFile(path.join(options.output,'manifest.json'),JSON.stringify(one));
  await assert.rejects(validatePreparedRuntime(options),/缺少目标平台/);
  await validatePreparedRuntime({...options,platforms:['darwin-arm64']});
  await fs.writeFile(path.join(options.output,'manifest.json'),JSON.stringify({...options.manifest,nodeVersion:'18.0.0'}));await assert.rejects(validatePreparedRuntime(options),/版本信息不匹配/);
}));

test('universal Mach-O must contain the target architecture and a complete table',()=>{
  const fat=Buffer.alloc(48);fat.writeUInt32BE(0xcafebabe,0);fat.writeUInt32BE(2,4);fat.writeUInt32BE(0x01000007,8);fat.writeUInt32BE(0x0100000c,28);
  assert.equal(binaryMatches(fat,'darwin-arm64'),true);assert.equal(binaryMatches(fat,'linux-x64'),false);
  fat.writeUInt32BE(1,4);assert.equal(binaryMatches(fat,'darwin-arm64'),false);
  fat.writeUInt32BE(8,4);assert.equal(binaryMatches(fat,'darwin-arm64'),false);
});
test('reviewed lifecycle skips require exact package versions, scripts, and script hashes',()=>fixture(async dir=>{
  const metadata={name:'@google/genai',version:'1.52.0',scripts:{preinstall:"echo 'preinstall: no-op'"}};
  await auditLifecycle(metadata,dir,'linux-x64',dir);
  await assert.rejects(auditLifecycle({...metadata,version:'1.53.0'},dir,'linux-x64',dir),/audited/);
  await assert.rejects(auditLifecycle({...metadata,scripts:{...metadata.scripts,postinstall:'node download.js'}},dir,'linux-x64',dir),/audited/);
  await fs.writeFile(path.join(dir,'install.js'),'unexpected esbuild lifecycle content');
  await assert.rejects(auditLifecycle({name:'esbuild',version:'0.28.1',scripts:{postinstall:'node install.js'}},dir,'linux-x64',dir),/recipe changed/);
  await fs.mkdir(path.join(dir,'scripts'));await fs.writeFile(path.join(dir,'scripts/postinstall.js'),'unreviewed protobuf lifecycle');
  await assert.rejects(auditLifecycle({name:'protobufjs',version:'7.6.6',scripts:{postinstall:'node scripts/postinstall'}},dir,'linux-x64',dir),/audited/);
}));
test('embedded example package metadata is not an installed dependency',()=>fixture(async dir=>{
  await installedSdk(dir);const example=path.join(dir,SDK,'examples/demo');await fs.mkdir(example,{recursive:true});
  await fs.writeFile(path.join(example,'package.json'),JSON.stringify({name:'example-only',scripts:{install:'not executed'}}));
  await auditDependencies(dir,'linux-x64','1.0.0');
}));
for (const platform of ['darwin-arm64', 'linux-x64', 'linux-arm64']) test('target pruning retains only ' + platform + ' optional payloads and unrelated files',()=>fixture(async dir=>{
  const prefix=SDK+'/node_modules/',locations=['@esbuild/darwin-arm64','@esbuild/linux-x64','@esbuild/linux-arm64','@mariozechner/clipboard-darwin-arm64','@mariozechner/clipboard-linux-x64-gnu','@mariozechner/clipboard-linux-arm64-gnu','@mariozechner/clipboard-linux-arm64-musl'];
  const lock={packages:{}};
  for(const name of locations) {
    const relative=prefix+name;await fs.mkdir(path.join(dir,relative),{recursive:true});await fs.writeFile(path.join(dir,relative,'payload'),'fixture');
    lock.packages['node_modules/'+relative]={version:name.startsWith('@esbuild/')?'0.28.1':'0.3.9',optional:true};
  }
  const tui=prefix+'@earendil-works/pi-tui';lock.packages['node_modules/'+tui]={version:'1.10.0'};
  for(const p of ['darwin-arm64','darwin-x64','win32-arm64','win32-x64','linux-arm64','linux-x64']) await fs.mkdir(path.join(dir,tui,'native',p.split('-')[0],'prebuilds',p),{recursive:true});
  await fs.writeFile(path.join(dir,'unrelated'),'keep');
  await prepareTargetDependencies(dir,platform,lock);
  for(const name of locations) {
    const exists=await fs.access(path.join(dir,prefix+name)).then(()=>true,()=>false);
    assert.equal(exists,name === '@esbuild/'+platform || name === '@mariozechner/clipboard-'+platform+(platform.startsWith('linux-')?'-gnu':''));
  }
  assert.equal(await fs.readFile(path.join(dir,'unrelated'),'utf8'),'keep');
  assert.equal(await fs.access(path.join(dir,tui,'native/darwin/prebuilds/darwin-arm64')).then(()=>true,()=>false),platform==='darwin-arm64');
  assert.equal(await fs.access(path.join(dir,tui,'native/linux/prebuilds/linux-x64')).then(()=>true,()=>false),platform==='linux-x64');
  assert.equal(await fs.access(path.join(dir,tui,'native/linux/prebuilds/linux-arm64')).then(()=>true,()=>false),platform==='linux-arm64');
  lock.packages['node_modules/'+prefix+'@esbuild/linux-x64'].optional=false;
  await assert.rejects(prepareTargetDependencies(dir,platform,lock),/needs review/);
  lock.packages['node_modules/'+prefix+'@esbuild/linux-x64'].optional=true;
  lock.packages['node_modules/'+tui].version='1.6.2';
  await assert.rejects(prepareTargetDependencies(dir,platform,lock),/native pruning recipe needs review/);
}));
