#!/usr/bin/env node
/** Build versioned remote runtimes. The HAP carries the archives; the phone uploads them over SSH. */
import fs from 'node:fs/promises';
import path from 'node:path';
import https from 'node:https';
import { createHash } from 'node:crypto';
import { spawn } from 'node:child_process';
import { fileURLToPath } from 'node:url';
import { createRequire } from 'node:module';
import { prepareMihomoRuntime } from './prepare-mihomo-runtime.mjs';
import { prepareSubscriptionParser } from './prepare-subscription-parser.mjs';
import { clientRuntimeManifest, RUNTIME_ARCHIVE, RUNTIME_DIRECTORY } from './runtime-distribution.mjs';
import { prepareCuratedCatalog } from './prepare-curated-catalog.mjs';

export const VERSION = '0.1.55';
export const NODE_VERSION = '22.23.0';
export const SDK = '@earendil-works/pi-coding-agent';
export const TARGETS = Object.freeze({
  'darwin-arm64': { os: 'darwin', arch: 'arm64' },
  'linux-x64': { os: 'linux', arch: 'x64', libc: 'glibc' },
  'linux-arm64': { os: 'linux', arch: 'arm64', libc: 'glibc' },
  'openharmony-arm64': { os: 'openharmony', arch: 'arm64', portable: true }
});
const repo = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
export function sha256(bytes) { return createHash('sha256').update(bytes).digest('hex'); }
export function nodeArchive(platform) {
  if (!TARGETS[platform] || TARGETS[platform].portable) throw Error('No bundled Node for ' + platform);
  return 'node-v' + NODE_VERSION + '-' + platform + '.tar.gz';
}
export function parseShasums(text) {
  const sums = new Map();
  for (const line of text.split(/\r?\n/)) {
    if (!line.trim()) continue;
    const match = /^([a-f0-9]{64})\s+\*?([A-Za-z0-9._/-]+)$/.exec(line);
    if (!match || match[2].startsWith('/') || match[2].split('/').some(part => !part || part === '..' || part === '.') || sums.has(match[2])) throw Error('Invalid or duplicate official Node SHASUMS entry');
    sums.set(match[2], match[1]);
  }
  return sums;
}
export function verifyArchive(bytes, filename, sums) {
  const expected = sums.get(filename);
  if (!expected) throw Error('Node SHASUMS does not contain ' + filename);
  if (sha256(bytes) !== expected) throw Error('Node archive SHA256 mismatch: ' + filename);
}
export function validateLock(pkg, lock) {
  if (pkg.version !== VERSION) throw Error('packages/remote/package.json version must match remote CLI ' + VERSION);
  if (!lock || lock.lockfileVersion < 2 || !lock.packages || !lock.packages[''])
    throw Error('A complete npm package-lock.json (lockfileVersion >= 2) is required');
  const root = lock.packages[''];
  const dependencies = pkg.dependencies || {};
  if (JSON.stringify(Object.entries(dependencies).sort()) !== JSON.stringify(Object.entries(root.dependencies || {}).sort()))
    throw Error('package-lock.json is out of sync with packages/remote/package.json');
  const pinned = dependencies[SDK];
  if (!/^\d+\.\d+\.\d+(?:-[0-9A-Za-z.-]+)?$/.test(pinned || '')) throw Error('Pin an exact production Pi SDK version in packages/remote/package.json');
  if (lock.packages['node_modules/' + SDK]?.version !== pinned) throw Error('Locked Pi SDK is missing or does not match package.json');
  for (const [location, entry] of Object.entries(lock.packages)) {
    if (!location) continue;
    // npm's own dependency tree is shipped inside its integrity-checked tarball.
    // These lock records deliberately have no separate registry tarball.
    if (location.startsWith('node_modules/npm/node_modules/') && !location.split('/').includes('..') && entry.inBundle === true && !entry.link && entry.version && lock.packages['node_modules/npm']?.integrity) continue;
    if (!location.startsWith('node_modules/') || location.split('/').includes('..') || entry.link || !entry.version ||
        !/^https:\/\//.test(entry.resolved || '') || !/^sha(256|384|512)-[A-Za-z0-9+/]+=*$/.test(entry.integrity || ''))
      throw Error('Lock entry requires an immutable HTTPS tarball and integrity: ' + location);
  }
  return pinned;
}
export function binaryPlatform(bytes) {
  if (bytes.length < 20) return null;
  if (bytes[0] === 0x7f && bytes.subarray(1,4).toString() === 'ELF') {
    const machine = bytes[5] === 1 ? bytes.readUInt16LE(18) : bytes.readUInt16BE(18);
    return 'linux-' + (machine === 62 ? 'x64' : machine === 183 ? 'arm64' : 'unsupported-' + machine);
  }
  if (bytes.readUInt32LE(0) === 0xfeedfacf || bytes.readUInt32LE(0) === 0xfeedface) {
    const cpu = bytes.readUInt32LE(4);
    return 'darwin-' + (cpu === 0x0100000c ? 'arm64' : cpu === 0x01000007 ? 'x64' : 'unsupported-' + cpu);
  }
  if (bytes.readUInt32BE(0) === 0xcafebabe || bytes.readUInt32BE(0) === 0xcafebabf) return 'darwin-universal';
  if (bytes[0] === 0x4d && bytes[1] === 0x5a) return 'windows';
  return null;
}
/** Universal Mach-O is accepted only when its architecture table includes the target. */
export function binaryMatches(bytes, platform) {
  const detected = binaryPlatform(bytes);
  if (detected !== 'darwin-universal') return detected === platform;
  if (!platform.startsWith('darwin-') || bytes.length < 8) return false;
  const count = bytes.readUInt32BE(4), stride = bytes.readUInt32BE(0) === 0xcafebabf ? 32 : 20;
  if (!count || count > 64 || 8 + count * stride > bytes.length) return false;
  const expected = platform === 'darwin-arm64' ? 0x0100000c : platform === 'darwin-x64' ? 0x01000007 : -1;
  for (let i = 0; i < count; i++) if (bytes.readUInt32BE(8 + i * stride) === expected) return true;
  return false;
}
function isInstalledPackageJson(base, filename) {
  const relative = path.relative(base, filename).split(path.sep).join('/').split('/node_modules/').at(-1);
  return /^(?:@[^/]+\/)?[^/]+\/package\.json$/.test(relative);
}
/** Reviewed skips: never execute cross-platform lifecycle scripts or their download fallbacks. */
export async function auditLifecycle(metadata, packageDirectory, platform, modulesDirectory) {
  const scripts = Object.fromEntries(['preinstall','install','postinstall'].filter(key => metadata.scripts?.[key]).map(key => [key, metadata.scripts[key]]));
  if (!Object.keys(scripts).length) return;
  const exact = expected => JSON.stringify(scripts) === JSON.stringify(expected);
  if (metadata.name === '@google/genai' && ['1.52.0', '2.21.0'].includes(metadata.version) && exact({preinstall: "echo 'preinstall: no-op'"})) return;
  if (metadata.name === 'protobufjs' && ['7.6.5','7.6.6'].includes(metadata.version) && exact({postinstall:'node scripts/postinstall'})) {
    // This script only warns about dependent version schemes; no runtime files are generated.
    const bytes = await fs.readFile(path.join(packageDirectory,'scripts/postinstall.js'));
    if (sha256(bytes) === '5af8463b97ee8e309b4a2111f9479bacdf0c180de0ca0155527679b1fc6d9e6c') return;
  }
  if (metadata.name === 'esbuild' && ['0.28.1', '0.28.2'].includes(metadata.version) && exact({postinstall:'node install.js'})) {
    // The shipped JS loader resolves a platform optional dependency without install.js.
    // install.js only validates/optimizes that binary, or downloads a missing fallback.
    const install = await fs.readFile(path.join(packageDirectory,'install.js'));
    if (sha256(install) !== '612294e278914443bdcf81cb17f54afec34dbdd2ebd999a6ee187912320cc315') throw Error('esbuild install recipe changed; audit required');
    const dependency = '@esbuild/' + platform, relative = dependency + '/bin/esbuild';
    let binary;
    try { binary = createRequire(path.join(packageDirectory,'package.json')).resolve(relative); }
    catch { throw Error('Missing esbuild optional binary for ' + platform); }
    const actual = await fs.realpath(binary), base = await fs.realpath(modulesDirectory);
    if (!actual.startsWith(base + path.sep)) throw Error('esbuild binary resolves outside the runtime bundle');
    const binaryPackage = JSON.parse(await fs.readFile(path.resolve(actual,'../../package.json'),'utf8'));
    const bytes = await fs.readFile(actual);
    if (binaryPackage.name !== dependency || binaryPackage.version !== metadata.version || !binaryMatches(bytes,platform) ||
        sha256(bytes) !== metadata['esbuild.binaryHashes']?.[relative]) throw Error('esbuild binary integrity or target mismatch: ' + platform);
    return;
  }
  throw Error('Dependency requires an audited platform install recipe: ' + (metadata.name || packageDirectory));
}
/** Prune only reviewed platform payloads in a fresh staging directory. */
export async function prepareTargetDependencies(directory, platform, lock) {
  if (!TARGETS[platform]) throw Error('Unsupported platform: ' + platform);
  const base = await fs.realpath(directory);
  const remove = async relative => {
    const target = path.resolve(base, relative);
    if (!target.startsWith(base + path.sep)) throw Error('Invalid target dependency path');
    try {
      const real = await fs.realpath(target);
      if (!real.startsWith(base + path.sep)) throw Error('Target dependency path escapes staging directory');
      await fs.rm(target, {recursive:true, force:true});
    } catch (error) { if (error.code !== 'ENOENT') throw error; }
  };
  for (const [location, entry] of Object.entries(lock.packages || {})) {
    if (!location.startsWith('node_modules/')) continue;
    const relative = location.slice('node_modules/'.length);
    const name = relative.split('/node_modules/').at(-1);
    const esbuild = name.startsWith('@esbuild/');
    const clipboard = name.startsWith('@mariozechner/clipboard-');
    if (esbuild || clipboard) {
      if (entry.optional !== true || !(esbuild ? ['0.28.1', '0.28.2'] : ['0.3.9']).includes(entry.version))
        throw Error('Platform pruning recipe needs review: ' + name);
      const wanted = TARGETS[platform].portable ? '' : esbuild ? '@esbuild/' + platform : '@mariozechner/clipboard-' + platform + (platform.startsWith('linux-') ? '-gnu' : '');
      if (name !== wanted) await remove(relative);
    }
    if (name === '@earendil-works/pi-tui') {
      if (entry.version !== '1.10.0') throw Error('Pi TUI native pruning recipe needs review');
      // The reviewed loader branches on process.platform/arch before constructing these paths.
      for (const candidate of ['darwin-arm64','darwin-x64','win32-arm64','win32-x64','linux-arm64','linux-x64']) {
        if (candidate !== platform) await remove(relative + '/native/' + candidate.split('-')[0] + '/prebuilds/' + candidate);
      }
    }
  }
}
function supports(list, value) {
  if (!Array.isArray(list) || !list.length) return true;
  if (list.includes('!' + value)) return false;
  const positive = list.filter(item => !item.startsWith('!'));
  return !positive.length || positive.includes(value) || positive.includes('any');
}
export async function auditDependencies(directory, platform, expectedSdkVersion) {
  const target = TARGETS[platform];
  if (!target) throw Error('Unsupported platform: ' + platform);
  const base = await fs.realpath(directory);
  const sdk = JSON.parse(await fs.readFile(path.join(base, SDK, 'package.json'), 'utf8').catch(() => { throw Error('Installed Pi SDK is missing'); }));
  if (sdk.version !== expectedSdkVersion) throw Error('Installed Pi SDK version differs from the lock');
  const sdkEntry = typeof sdk.main === 'string' ? sdk.main : './dist/index.js';
  if (!path.resolve(base, SDK, sdkEntry).startsWith(path.join(base, SDK) + path.sep)) throw Error('Invalid SDK entrypoint');
  await fs.access(path.resolve(base, SDK, sdkEntry)).catch(() => { throw Error('Pi SDK distribution/entrypoint is missing'); });
  const walk = async (dir) => {
    for (const name of await fs.readdir(dir)) {
      const filename = path.join(dir, name), info = await fs.lstat(filename);
      if (info.isSymbolicLink()) {
        const resolved = await fs.realpath(filename);
        if (resolved !== base && !resolved.startsWith(base + path.sep)) throw Error('Dependency symlink escapes package: ' + filename);
        continue;
      }
      if (info.isDirectory()) { await walk(filename); continue; }
      if (!info.isFile()) throw Error('Unsupported dependency file type: ' + filename);
      if (name === 'package.json' && isInstalledPackageJson(base, filename)) {
        const metadata = JSON.parse(await fs.readFile(filename, 'utf8'));
        if (!supports(metadata.os, target.os) || !supports(metadata.cpu, target.arch) || (target.libc && !supports(metadata.libc, target.libc)))
          throw Error('Dependency target mismatch: ' + (metadata.name || filename) + ' for ' + platform);
        await auditLifecycle(metadata, path.dirname(filename), platform, base);
      }
      const handle = await fs.open(filename, 'r');
      const header = Buffer.alloc(4096); let length;
      try { ({ bytesRead: length } = await handle.read(header, 0, header.length, 0)); } finally { await handle.close(); }
      const detected = binaryPlatform(header.subarray(0,length));
      if (detected && (target.portable || !binaryMatches(header.subarray(0,length), platform)))
        throw Error('Native dependency does not match ' + platform + ': ' + path.relative(base, filename) + ' (' + detected + ')');
      if (/\.node$/.test(name) && !detected) throw Error('Unrecognized native addon: ' + filename);
      // WebAssembly is portable; architecture checks still apply to all native siblings.
    }
  };
  await walk(base);
}
export function validateTarEntries(listing, topLevel) {
  for (const entry of listing.trim().split(/\r?\n/)) {
    if (!entry || entry.startsWith('/') || entry.split('/').includes('..') || !entry.startsWith(topLevel + '/'))
      throw Error('Unexpected path in Node archive');
  }
}
function command(bin, args, cwd, env = process.env, capture = false) {
  return new Promise((resolve,reject) => {
    const child = spawn(bin,args,{cwd,env,stdio:capture ? ['ignore','pipe','pipe'] : 'inherit'});
    let output='', error='';
    if(capture) { child.stdout.on('data',data => { output+=data; }); child.stderr.on('data',data => { error+=data; }); }
    child.once('error',reject);
    child.once('exit',code => code === 0 ? resolve(output) : reject(Error(bin + ' failed (' + code + ')' + (error ? ': ' + error : ''))));
  });
}
async function download(url, destination) {
  if (new URL(url).origin !== 'https://nodejs.org') throw Error('Node downloads must use official HTTPS origin');
  const temporary = destination + '.partial';
  await fs.rm(temporary,{force:true});
  try {
    const bytes = await new Promise((resolve,reject) => {
      const request = https.get(url, response => {
        if(response.statusCode !== 200) { response.resume(); reject(Error('Official Node download returned HTTP ' + response.statusCode)); return; }
        const chunks=[]; let length=0;
        response.on('data',chunk => { length+=chunk.length; if(length>150*1024*1024) response.destroy(Error('Node download exceeds size limit')); else chunks.push(chunk); });
        response.once('error',reject); response.once('end',()=>resolve(Buffer.concat(chunks)));
      });
      request.setTimeout(60000,()=>request.destroy(Error('Official Node download timed out')));
      request.once('error',reject);
    });
    await fs.writeFile(temporary,bytes,{mode:0o600}); await fs.rename(temporary,destination);
  } finally { await fs.rm(temporary,{force:true}); }
}
const DEVELOPMENT_FILE = /\.(?:map|d\.[cm]?ts)$/;
/** Drop type declarations, source maps and package docs. Pi reads its own README, docs and examples at runtime. */
export async function pruneRuntime(directory) {
  const sdk = path.sep + 'node_modules' + path.sep + SDK.replace('/', path.sep) + path.sep;
  const walk = async (dir, dependencies) => {
    for (const entry of await fs.readdir(dir, { withFileTypes: true })) {
      const absolute = path.join(dir, entry.name);
      if (entry.isDirectory()) { await walk(absolute, dependencies || entry.name === 'node_modules'); continue; }
      if (!dependencies || !entry.isFile()) continue;
      const documentation = /\.md$/i.test(entry.name) && !/^(?:licen[cs]e|notice)/i.test(entry.name) && !absolute.includes(sdk);
      if (DEVELOPMENT_FILE.test(entry.name) || documentation) await fs.rm(absolute);
    }
  };
  await walk(directory, false);
  for (const relative of ['openai/src', 'npm/docs', 'npm/man'])
    await fs.rm(path.join(directory, 'packages/remote/node_modules', relative), { recursive: true, force: true });
}
const ARCHIVE_TIME = new Date('2020-01-01T00:00:00Z');
/** Same files produce the same bytes: sorted entries, fixed owner, mode and time, single-threaded xz. */
export async function packDirectory(directory, outputFile) {
  const entries = [];
  const walk = async relative => {
    for (const name of (await fs.readdir(path.join(directory, relative))).sort()) {
      const next = relative ? relative + '/' + name : name, absolute = path.join(directory, next);
      const info = await fs.lstat(absolute);
      entries.push(next);
      if (info.isDirectory()) { await fs.chmod(absolute, 0o755); await walk(next); }
      else if (info.isFile()) await fs.chmod(absolute, info.mode & 0o111 ? 0o755 : 0o644);
      await fs.lutimes(absolute, ARCHIVE_TIME, ARCHIVE_TIME);
    }
  };
  for (const name of ['bin', 'packages', 'plugins']) {
    try { await fs.access(path.join(directory, name)); } catch (error) { if (error.code === 'ENOENT') continue; throw error; }
    entries.push(name); await walk(name);
    await fs.chmod(path.join(directory, name), 0o755); await fs.utimes(path.join(directory, name), ARCHIVE_TIME, ARCHIVE_TIME);
  }
  const list = outputFile + '.list';
  await fs.writeFile(list, entries.join('\n') + '\n');
  try {
    // Host xattrs are not runtime data and flood GNU tar stderr when built on macOS.
    await command('/usr/bin/tar', ['--no-xattrs', '--no-mac-metadata', '--uid', '0', '--gid', '0', '--uname', 'root', '--gname', 'root',
      '-n', '--options', 'xz:compression-level=9', '-cJf', outputFile, '-T', list], directory, { ...process.env, COPYFILE_DISABLE: '1' });
  } finally { await fs.rm(list, { force: true }); }
  const bytes = await fs.readFile(outputFile);
  return { sha256: sha256(bytes), size: bytes.length };
}
export function manifestFor(targets) {
  if (!targets.length || new Set(targets.map(t=>t.platform)).size !== targets.length) throw Error('Invalid manifest targets');
  for (const entry of targets) {
    if (!TARGETS[entry.platform] || !RUNTIME_ARCHIVE.test(entry.asset) || !/^[a-f0-9]{64}$/.test(entry.sha256) || !Number.isSafeInteger(entry.size) || entry.size<=0)
      throw Error('Invalid runtime manifest entry');
  }
  return clientRuntimeManifest({version:VERSION,targets});
}
export function parseArgs(args) {
  const options={platforms:Object.keys(TARGETS),cache:path.join(repo,'.agent-runtime-cache'),output:path.join(repo,RUNTIME_DIRECTORY),npm:process.env.NERVLET_NPM || 'npm',offline:false,force:false};
  for(let i=0;i<args.length;i++) {
    const arg=args[i];
    if(arg==='--offline') {options.offline=true;continue;}
    if(arg==='--force') {options.force=true;continue;}
    if(arg==='--help') {options.help=true;continue;}
    const key={'--node-archives':'archives','--shasums':'shasums','--cache':'cache','--output':'output','--npm':'npm','--platforms':'platforms'}[arg];
    if(!key || !args[i+1] || args[i+1].startsWith('--')) throw Error('Unknown or incomplete argument: '+arg);
    const value=args[++i]; options[key]=key==='platforms'?value.split(','):key==='npm'?value:path.resolve(value);
  }
  if(options.platforms.some(value=>!TARGETS[value]) || !options.platforms.length || new Set(options.platforms).size!==options.platforms.length) throw Error('Supported platforms: '+Object.keys(TARGETS).join(','));
  if(options.offline && options.platforms.some(platform => !TARGETS[platform].portable) && (!options.archives || !options.shasums)) throw Error('--offline requires --node-archives and --shasums from a previously verified official release');
  if(options.archives && !options.shasums) throw Error('Local archives require their trusted official --shasums file');
  return options;
}
export async function runtimeSourceDigest(remoteDirectory = path.join(repo,'packages/remote'), builderPath = fileURLToPath(import.meta.url)) {
  const hash=createHash('sha256');
  const include=async(relative,filename)=>{hash.update(relative+'\0');hash.update(await fs.readFile(filename));hash.update('\0');};
  await include('package.json',path.join(remoteDirectory,'package.json'));
  await include('package-lock.json',path.join(remoteDirectory,'package-lock.json'));
  const walk=async(dir,relative)=>{
    for(const name of (await fs.readdir(dir)).sort()) {
      const absolute=path.join(dir,name),next=relative+'/'+name,info=await fs.lstat(absolute);
      if(['node_modules','.venv','__pycache__'].includes(name))continue;
      if(info.isDirectory()) await walk(absolute,next);
      else if(info.isFile()) await include(next,absolute);
      else throw Error('Remote source must contain only regular files/directories: '+next);
    }
  };
  await walk(path.join(remoteDirectory,'src'),'src');
  await walk(path.join(remoteDirectory,'skills'),'skills');
  const plugins=path.resolve(remoteDirectory,'../../plugins');
  try { await fs.access(plugins);await walk(plugins,'plugins'); } catch(error) { if(error.code!=='ENOENT')throw error; }
  await include('prepare-agent-runtime.mjs',builderPath);
  await include('prepare-subscription-parser.mjs',path.join(repo,'scripts/prepare-subscription-parser.mjs'));
  await include('mihomo-native-lock.json',path.join(repo,'scripts/mihomo-native-lock.json'));
  await include('prepare-mihomo-runtime.mjs',path.join(repo,'scripts/prepare-mihomo-runtime.mjs'));
  await include('runtime-distribution.mjs',path.join(repo,'scripts/runtime-distribution.mjs'));
  return hash.digest('hex');
}
/** Read-only release gate. No downloads, installs, or generation during ordinary HAP builds. */
export async function validatePreparedRuntime(options={}) {
  const remote=options.remote || path.join(repo,'packages/remote');
  const output=options.output || path.join(repo,RUNTIME_DIRECTORY);
  let manifest,pkg,lock;
  try {
    manifest=JSON.parse(await fs.readFile(path.join(output,'manifest.json'),'utf8'));
    pkg=JSON.parse(await fs.readFile(path.join(remote,'package.json'),'utf8'));
    lock=JSON.parse(await fs.readFile(path.join(remote,'package-lock.json'),'utf8'));
  } catch {throw Error('完整 Agent 运行包或依赖锁缺失；请先运行 node scripts/prepare-agent-runtime.mjs，或使用 --compile-only 仅检查编译');}
  const sdkVersion=validateLock(pkg,lock);
  manifestFor(manifest.targets || []);
  if(manifest.format!==3 || manifest.version!==VERSION || manifest.nodeVersion!==NODE_VERSION || manifest.sdkVersion!==sdkVersion)
    throw Error('Agent 运行包版本信息不匹配，请重新运行 prepare-agent-runtime.mjs');
  const digest=await runtimeSourceDigest(remote,options.builderPath || fileURLToPath(import.meta.url));
  if(manifest.sourceSha256!==digest) throw Error('Agent 运行包已陈旧：远端源码、锁文件或构建器已变化，请重新准备运行包');
  for(const platform of options.platforms || Object.keys(TARGETS)) {
    if(!manifest.targets.some(target=>target.platform===platform)) throw Error('完整 Agent 运行包缺少目标平台：'+platform);
  }
  for(const target of manifest.targets) {
    let bytes;
    try {bytes=await fs.readFile(path.join(output,path.basename(target.asset)));}
    catch {throw Error('Agent 运行包资源缺失：'+target.asset);}
    if(bytes.length!==target.size || sha256(bytes)!==target.sha256) throw Error('Agent 运行包资源校验失败：'+target.asset);
  }
  return manifest;
}
/** Copy the verified archives and their manifest into the HAP resources. */
export async function writeClientRuntimeManifest(manifest, source = path.join(repo,RUNTIME_DIRECTORY), directory = path.join(repo,'entry/src/main/resources/rawfile/remote')) {
  await fs.mkdir(directory,{recursive:true});
  const keep=new Set(manifest.targets.map(target=>path.basename(target.asset)));
  for(const name of await fs.readdir(directory)) {
    if(/^nervlet-remote-[A-Za-z0-9.-]+-[a-f0-9]{12}\.tar\.(?:gz|xz)$/.test(name) && !keep.has(name)) await fs.rm(path.join(directory,name));
  }
  for(const target of manifest.targets) {
    const name=path.basename(target.asset), destination=path.join(directory,name);
    const current=await fs.stat(destination).catch(()=>undefined);
    if(current?.size===target.size)continue;
    await fs.copyFile(path.join(source,name),destination+'.partial');
    await fs.rename(destination+'.partial',destination);
  }
  const descriptor=clientRuntimeManifest(manifest);
  const temporary=path.join(directory,'manifest.json.partial');
  await fs.writeFile(temporary,JSON.stringify(descriptor,null,2)+'\n');
  await fs.rename(temporary,path.join(directory,'manifest.json'));
  return descriptor;
}
export function requireImmutableRuntimeRelease(previous, sourceDigest, targets = []) {
  if (previous?.version !== VERSION) return;
  if (previous.sourceSha256 && previous.sourceSha256 !== sourceDigest)
    throw Error('Runtime source changed without a release version bump. Increment the runtime package, daemon and builder versions before rebuilding.');
  for (const target of targets) {
    const existing = previous.targets?.find(entry => entry.platform === target.platform);
    if (existing && existing.sha256 !== target.sha256)
      throw Error('Runtime archive changed within the same release. Reuse the published bytes or increment the runtime version.');
  }
}
export async function prepare(options) {
  await prepareCuratedCatalog();
  const source=path.join(repo,'packages/remote');
  let pkg,lock;
  try {pkg=JSON.parse(await fs.readFile(path.join(source,'package.json'),'utf8'));lock=JSON.parse(await fs.readFile(path.join(source,'package-lock.json'),'utf8'));}
  catch {throw Error('packages/remote/package.json and a complete package-lock.json are required; no runtime assets generated');}
  const sdkVersion=validateLock(pkg,lock);
  const sourceDigest=await runtimeSourceDigest(source);
  let previous;
  try { previous=JSON.parse(await fs.readFile(path.join(options.output,'manifest.json'),'utf8')); } catch { /* No prior release. */ }
  requireImmutableRuntimeRelease(previous,sourceDigest);
  // Reuse verified bytes for the same source, including CI retries. Repacking identical
  // npm files with different timestamps must not silently change a stable mirror's identity.
  if(!options.force) {
    let prepared;
    try { prepared=await validatePreparedRuntime({output:options.output,platforms:options.platforms}); } catch { /* Missing/stale cache is rebuilt. */ }
    if(prepared && prepared.targets.map(target=>target.platform).sort().join(',')===options.platforms.slice().sort().join(',')) {
      await writeClientRuntimeManifest(prepared,options.output);
      return prepared;
    }
  }
  const npmVersion=(await command(options.npm,['--version'],repo,process.env,true)).trim();
  if(Number(npmVersion.split('.')[0])<11) throw Error('Runtime package builder requires npm >= 11 for explicit target os/cpu/libc installation');
  const daemon=await fs.readFile(path.join(source,'src/daemon.mjs'),'utf8');
  if(!daemon.includes("export const VERSION = '"+VERSION+"'")) throw Error('Remote CLI VERSION differs from runtime manifest version');
  await fs.access(path.join(source,'src/cli.mjs'));
  await fs.mkdir(options.cache,{recursive:true});
  let sums;
  if (options.platforms.some(platform => !TARGETS[platform].portable)) {
    const sumsPath=options.shasums || path.join(options.cache,'SHASUMS256-v'+NODE_VERSION+'.txt');
    if(!options.shasums) await download('https://nodejs.org/dist/v'+NODE_VERSION+'/SHASUMS256.txt',sumsPath);
    sums=parseShasums(await fs.readFile(sumsPath,'utf8'));
  }
  const stage=await fs.mkdtemp(path.join(options.cache,'build-'));
  const targets=[];
  try {
    for(const platform of options.platforms) {
      const bundle=path.join(stage,platform), remote=path.join(bundle,'packages/remote'), target=TARGETS[platform];
      await fs.mkdir(remote,{recursive:true});
      if (!target.portable) {
        const filename=nodeArchive(platform), archive=path.join(options.archives || options.cache,filename);
        if(!options.archives) {
          try {await fs.access(archive);} catch {await download('https://nodejs.org/dist/v'+NODE_VERSION+'/'+filename,archive);}
        }
        verifyArchive(await fs.readFile(archive),filename,sums);
        const top='node-v'+NODE_VERSION+'-'+platform;
        validateTarEntries(await command('/usr/bin/tar',['-tzf',archive],stage,process.env,true),top);
        await command('/usr/bin/tar',['-xzf',archive,'-C',bundle,'--strip-components=1',top+'/bin/node',top+'/LICENSE'],stage);
        const nodePath=path.join(bundle,'bin/node');
        const nodeInfo=await fs.lstat(nodePath);
        if(!nodeInfo.isFile() || binaryPlatform(await fs.readFile(nodePath))!==platform) throw Error('Node runtime architecture mismatch: '+platform);
        await fs.rename(path.join(bundle,'LICENSE'),path.join(bundle,'bin/NODE_LICENSE'));
        const subscriptionParser=await prepareSubscriptionParser(platform,{offline:options.offline});
        if(binaryPlatform(await fs.readFile(subscriptionParser.executable))!==platform) throw Error('Subscription parser architecture mismatch: '+platform);
        await fs.copyFile(subscriptionParser.executable,path.join(bundle,'bin/agentgo-subscription'));
        await fs.chmod(path.join(bundle,'bin/agentgo-subscription'),0o700);
        const mihomo=await prepareMihomoRuntime(platform,{offline:options.offline});
        await fs.copyFile(mihomo.executable,path.join(bundle,'bin/mihomo'));
        await fs.chmod(path.join(bundle,'bin/mihomo'),0o700);
        await fs.copyFile(path.join(repo,'third_party/mihomo/LICENSE'),path.join(bundle,'bin/MIHOMO_LICENSE'));
      }
      await fs.cp(path.join(source,'src'),path.join(remote,'src'),{recursive:true});
      await fs.cp(path.join(source,'skills'),path.join(remote,'skills'),{recursive:true});
      await fs.copyFile(path.join(source,'package.json'),path.join(remote,'package.json'));
      await fs.copyFile(path.join(source,'package-lock.json'),path.join(remote,'package-lock.json'));
      const npmArgs=['ci','--omit=dev','--ignore-scripts','--no-audit','--no-fund','--os='+target.os,'--cpu='+target.arch,'--cache='+path.join(options.cache,'npm')];
      if(target.libc) npmArgs.push('--libc='+target.libc);
      if(options.offline) npmArgs.push('--offline');
      await command(options.npm,npmArgs,remote);
      await prepareTargetDependencies(path.join(remote,'node_modules'),platform,lock);
      await auditDependencies(path.join(remote,'node_modules'),platform,sdkVersion);
      const pluginSource=path.join(repo,'plugins');
      const pluginDestination=path.join(bundle,'plugins');
      await fs.cp(pluginSource,pluginDestination,{recursive:true,filter:sourcePath=>!sourcePath.split(path.sep).some(part=>['node_modules','.venv','__pycache__'].includes(part))});
      for(const name of await fs.readdir(path.join(pluginDestination,'packages'))) {
        const plugin=path.join(pluginDestination,'packages',name);
        if(!(await fs.stat(plugin)).isDirectory())continue;
        const packageFile=path.join(plugin,'package.json');
        try {await fs.access(packageFile);}catch{continue;}
        // Curated MCP engines install on demand; only bundled Pi extensions need
        // their dependencies inside the base runtime archive.
        const metadata=JSON.parse(await fs.readFile(packageFile,'utf8'));
        if(!metadata.pi?.extensions)continue;
        await command(options.npm,[...npmArgs,'--legacy-peer-deps'],plugin);
      }
      await pruneRuntime(bundle);
      const temporaryArchive=path.join(stage,platform+'.tar.xz');
      const integrity=await packDirectory(bundle,temporaryArchive);
      const assetName='nervlet-remote-'+VERSION+'-'+platform+'-'+integrity.sha256.slice(0,12)+'.tar.xz';
      targets.push({platform,asset:'remote/'+assetName,...integrity,temporaryArchive});
    }
    const manifest=manifestFor(targets.map(({temporaryArchive,...entry})=>entry));
    requireImmutableRuntimeRelease(previous,sourceDigest,manifest.targets);
    if(await runtimeSourceDigest(source)!==sourceDigest) throw Error('Remote source changed during packaging; rerun without concurrent edits');
    manifest.sourceSha256=sourceDigest;
    manifest.nodeVersion=NODE_VERSION; manifest.sdkVersion=sdkVersion;
    await fs.mkdir(options.output,{recursive:true});
    // Content-addressed assets first; publish manifest last. A failed build keeps the old valid manifest.
    for(const target of targets) await fs.copyFile(target.temporaryArchive,path.join(options.output,path.basename(target.asset)));
    const temporaryManifest=path.join(options.output,'manifest.json.partial');
    await fs.writeFile(temporaryManifest,JSON.stringify(manifest,null,2)+'\n');
    await fs.rename(temporaryManifest,path.join(options.output,'manifest.json'));
    // Keep only this release in the upload directory. Historical archives stay in the build cache.
    const keep=new Set(manifest.targets.map(target=>path.basename(target.asset)));
    const retired=path.join(options.cache,'retired');
    await fs.mkdir(retired,{recursive:true});
    for(const name of await fs.readdir(options.output)) {
      if(/^nervlet-remote-[A-Za-z0-9.-]+-[a-f0-9]{12}\.tar\.(?:gz|xz)$/.test(name) && !keep.has(name))
        await fs.rename(path.join(options.output,name),path.join(retired,name));
    }
    await writeClientRuntimeManifest(manifest,options.output);
    return manifest;
  } finally {await fs.rm(stage,{recursive:true,force:true});}
}
if(process.argv[1] && path.resolve(process.argv[1])===fileURLToPath(import.meta.url)) {
  try {
    const options=parseArgs(process.argv.slice(2));
    if(options.help) console.log('Usage: node scripts/prepare-agent-runtime.mjs [--platforms darwin-arm64,linux-x64,linux-arm64,openharmony-arm64] [--node-archives DIR --shasums FILE] [--offline] [--force] [--cache DIR] [--output DIR] [--npm PATH]\nLocal archives and SHASUMS must come from the trusted official Node '+NODE_VERSION+' release. --offline also requires a populated npm cache.');
    else {const manifest=await prepare(options);console.log('Prepared Nervlet Remote '+manifest.version+': '+manifest.targets.map(t=>t.platform).join(', '));}
  } catch(error) {console.error('Agent runtime preparation failed: '+error.message);process.exitCode=1;}
}
