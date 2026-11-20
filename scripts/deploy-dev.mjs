import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { spawn, spawnSync } from 'node:child_process';
import { fileURLToPath, pathToFileURL } from 'node:url';
import { createRequire } from 'node:module';
import { resolveToolchain } from './harmony-toolchain.mjs';
import { DEV_BUNDLE, validateDevProduct, validateDevProvision } from './build-products.mjs';
import { readDevHap } from './dev-device.mjs';
import { RUNTIME_DIRECTORY } from './runtime-distribution.mjs';
import { baselineMatches, deploymentInputs, digest, parseDeployArguments, planDeployment } from './dev-deploy-plan.mjs';

const root = fs.realpathSync(path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..'));
const cliVersion = '1.3.0-stable';
const sleep = milliseconds => new Promise(resolve => setTimeout(resolve, milliseconds));
const alive = pid => { try { process.kill(pid, 0); return true; } catch { return false; } };

async function deploy() {
  const { target, full, stop } = parseDeployArguments(process.argv.slice(2));
  const toolchain = resolveToolchain();
  const JSON5 = createRequire(path.resolve(path.dirname(toolchain.hvigor), '../hvigor-ohos-plugin/package.json'))('json5');
  const cache = path.join(os.homedir(), 'Library/Caches/AgentGo/dev-deploy', digest(root).slice(0, 12), digest(target).slice(0, 12));
  fs.mkdirSync(cache, { recursive: true, mode: 0o700 });
  const project = path.join(cache, 'project');
  const statePath = path.join(cache, 'state.json');
  const lock = path.join(cache, 'deploy.lock');
  try { fs.mkdirSync(lock); } catch { throw new Error(`同一设备有部署正在执行；确认进程结束后再清理 ${lock}`); }
  if (!toolchain.javaHome) { fs.rmdirSync(lock); throw new Error('需要 JDK 21；请设置 JAVA_HOME。'); }
  const studio = toolchain.hvigor.includes('/Contents/tools/');
  const env = { ...toolchain.env,
    DEVECO_CLI_CLT_PATH: studio ? '' : path.resolve(path.dirname(toolchain.hvigor), '../..'),
    DEVECO_CLI_STUDIO_PATH: studio ? path.dirname(toolchain.sdk) : '',
    PATH: `${path.join(toolchain.javaHome, 'bin')}:${toolchain.env.PATH}` };
  const hdc = process.env.HDC || path.join(toolchain.sdk, 'default/openharmony/toolchains/hdc');
  const command = (binary, args, cwd = root, timeout = 120_000) => {
    const result = spawnSync(binary, args, { cwd, env, encoding: 'utf8', timeout, maxBuffer: 16 * 1024 * 1024 });
    const output = (result.stdout || '') + (result.stderr || '');
    if (result.error || result.status !== 0) throw new Error(`${path.basename(binary)} 执行失败：${output.slice(-3000)}`);
    return result.stdout || '';
  };
  const device = args => {
    const output = command(hdc, ['-t', target, ...args]);
    if (/\[Fail\]|\[CODE:\s*-\d+\]|error:|device not found/i.test(output)) throw new Error(output.trim());
    return output;
  };
  const installed = () => {
    const output = device(['shell', 'bm', 'dump', '-n', DEV_BUNDLE]);
    const info = JSON.parse(output.slice(output.indexOf('{')));
    if (info.name !== DEV_BUNDLE || info.applicationInfo?.debug !== true) throw new Error('设备上的应用不是 AgentGo Dev 调试版。');
    return { updateTime: info.updateTime, versionCode: info.versionCode, uid: info.uid };
  };
  const pid = () => device(['shell', 'pidof', DEV_BUNDLE]).trim();
  let state;
  try { state = JSON.parse(fs.readFileSync(statePath, 'utf8')); } catch { /* No reusable baseline. */ }
  function stopWatcher() {
    // Stop only the daemon for this isolated project, never the main project's daemon.
    const registry = path.join(process.env.HVIGOR_USER_HOME || path.join(os.homedir(), '.hvigor'), 'daemon/cache/daemon-sec.json');
    try {
      for (const daemon of Object.values(JSON.parse(fs.readFileSync(registry, 'utf8')))) {
        if (daemon.cwdPath === fs.realpathSync(project) && alive(daemon.pid)) process.kill(daemon.pid, 'SIGTERM');
      }
    } catch { /* Daemon already stopped or project not created yet. */ }
    if (state?.watchPid && alive(state.watchPid)) {
      const argv = command('/bin/ps', ['-p', String(state.watchPid), '-o', 'command=']);
      if (argv.includes('--hotreload') && argv.includes(target)) process.kill(state.watchPid, 'SIGTERM');
    }
    fs.rmSync(statePath, { force: true });
  }
  const started = performance.now();
  try {
    if (stop) { stopWatcher(); console.log('已停止该设备的 Dev 热重载监听；应用保持安装。'); return; }
    const cachedCli = path.join(os.homedir(), 'Library/Caches/AgentGo/tools/deveco-cli', cliVersion,
      'node_modules/@deveco/deveco-cli/dist/cli.js');
    const cli = process.env.DEVECO_CLI || (fs.existsSync(cachedCli) ? cachedCli : command('/usr/bin/which', ['devecocli']).trim());
    if (!fs.existsSync(cli)) throw new Error('未找到 DevEco CLI；请按 README 安装，或设置 DEVECO_CLI。');
    const cliCommand = args => command(toolchain.node, [cli, 'run', '--module', 'entry@dev', '--product', 'dev',
      '--device', target, ...args], project, 30_000);
    const files = command('/usr/bin/git', ['ls-files', '--cached', '--others', '--exclude-standard', '-z']).split('\0').filter(Boolean);
    const inputs = deploymentInputs(root, files);
    const profile = JSON5.parse(fs.readFileSync(path.join(root, 'build-profile.json5'), 'utf8'));
    validateDevProduct(profile);
    let signing = profile.app.signingConfigs?.find(item => item.name === profile.app.products.find(p => p.name === 'dev').signingConfig);
    if (!signing) {
      const local = JSON5.parse(fs.readFileSync(path.join(root, '.signing/build-profile.json5'), 'utf8'));
      signing = local.app.signingConfigs.find(item => item.name === 'dev');
    }
    if (!signing?.material) throw new Error('缺少 Dev 签名配置。');
    signing = structuredClone(signing);
    for (const key of ['storeFile', 'certpath', 'profile']) signing.material[key] = path.resolve(root, signing.material[key]);
    const provision = JSON.parse(command('openssl', ['cms', '-verify', '-inform', 'DER', '-in', signing.material.profile, '-noverify']));
    validateDevProvision(provision);
    inputs['#configuration'] = digest(JSON.stringify({ profile, signing, toolchain: toolchain.hvigor, cli,
      materials: ['storeFile', 'certpath', 'profile'].map(key => digest(fs.readFileSync(signing.material[key]))) }));
    let usable = false;
    try { usable = !full && state && alive(state.watchPid) && baselineMatches(state, installed()) && pid() === state.appPid; } catch { /* Full deployment. */ }
    const plan = planDeployment(usable ? state.inputs : undefined, inputs,
      file => fs.readFileSync(path.join(project, file), 'utf8'), file => fs.readFileSync(path.join(root, file), 'utf8'));
    if (plan.mode === 'unchanged') { console.log('设备与源码均未变化，无需部署。'); return; }
    if (plan.mode === 'hot') {
      console.log(`热重载 ${plan.files.length} 个 UI 文件；保留当前应用进程。`);
      for (const file of plan.files) fs.copyFileSync(path.join(root, file), path.join(project, file));
      fs.writeFileSync(path.join(project, '.hvigor/dev-changes.txt'), plan.files.join('\n') + '\n');
      try {
        const output = cliCommand(['--hotreload-apply', 'dev-changes.txt']);
        fs.writeFileSync(path.join(cache, 'last-patch.log'), output, { mode: 0o600 });
        if (!output.includes('hot reload applied successfully') || pid() !== state.appPid) throw new Error('补丁未确认成功，或应用进程已改变。');
        const query = device(['shell', 'bm', 'quickfix', '-q', '-b', DEV_BUNDLE]);
        if (!/type:\s*hotreload/.test(query)) throw new Error('设备未返回热重载补丁。');
        state.inputs = inputs;
        state.installed = installed();
        fs.writeFileSync(statePath, JSON.stringify(state), { mode: 0o600 });
        const patch = path.join(project, 'entry/build/dev/outputs/default/entry-default-signed.hqf');
        console.log(`热重载成功：${fs.statSync(patch).size} 字节，${((performance.now() - started) / 1000).toFixed(2)} 秒；PID ${state.appPid} 未变。`);
        return;
      } catch (error) { console.warn(`热重载失败，回退全量部署：${error.message}`); }
    } else console.log(`全量建立 Dev 基线：${full ? '指定 --full' : plan.reason}。`);
    stopWatcher();
    fs.mkdirSync(project, { recursive: true, mode: 0o700 });
    command('/usr/bin/rsync', ['-a', '--delete', '--exclude=.git/', '--exclude=.hvigor/', '--exclude=/build/', '--exclude=/entry/build/',
      '--exclude=.agent-runtime-cache/', '--exclude=.native-deps/', '--exclude=.venv/', '--exclude=__pycache__/',
      '--exclude=.signing/', '--exclude=.release-materials/', '--exclude=release-assets/', '--exclude=.ssh-test/',
      root + '/', project + '/'], root, 300_000);
    // Only the prepared native outputs are needed; historical downloads and build trees can be many GB.
    for (const directory of ['.native-deps/arm64-v8a', '.native-deps/mihomo/arm64-v8a', RUNTIME_DIRECTORY]) {
      const source = path.join(root, directory);
      if (fs.existsSync(source)) fs.cpSync(source, path.join(project, directory),
        { recursive: true, force: true, mode: fs.constants.COPYFILE_FICLONE });
    }
    // CLI 1.3 reads AppScope and the default signing slot even for a dev product.
    // Adapt only the private snapshot, leaving the checkout and stable product untouched.
    const appPath = path.join(project, 'AppScope/app.json5');
    const app = JSON5.parse(fs.readFileSync(appPath, 'utf8'));
    app.app.bundleName = DEV_BUNDLE;
    fs.writeFileSync(appPath, JSON.stringify(app, null, 2));
    profile.app.signingConfigs = [signing];
    for (const product of profile.app.products) product.signingConfig = signing.name;
    fs.writeFileSync(path.join(project, 'build-profile.json5'), JSON.stringify(profile, null, 2), { mode: 0o600 });
    // Prepare and validate all runtime/native assets using the normal build pipeline.
    const buildLog = command(toolchain.node, ['scripts/build-hap.mjs', '--product', 'dev'], project, 900_000);
    fs.writeFileSync(path.join(cache, 'full-build.log'), buildLog, { mode: 0o600 });
    readDevHap(path.join(project, 'entry/build/dev/outputs/dev/entry-dev-unsigned.hap'));
    // A fresh watch session must compile its worker, even if a previous build was cached.
    fs.rmSync(path.join(project, '.hvigor/cache/task-cache.json'), { force: true });
    command(toolchain.node, [toolchain.hvigor, '--sync', '-p', 'product=dev', '--daemon'], project);
    const watchLog = path.join(cache, 'watch.log');
    const descriptor = fs.openSync(watchLog, 'w', 0o600);
    const watch = spawn(toolchain.node, [cli, 'run', '--module', 'entry@dev', '--product', 'dev', '--device', target,
      '--hotreload'], { cwd: project, env, detached: true, stdio: ['ignore', descriptor, descriptor] });
    fs.closeSync(descriptor);
    watch.on('error', () => {});
    watch.unref();
    state = { schema: 1, watchPid: watch.pid, inputs };
    fs.writeFileSync(statePath, JSON.stringify(state), { mode: 0o600 });
    let ready = false;
    for (let elapsed = 0; elapsed < 900_000; elapsed += 500) {
      const log = fs.readFileSync(watchLog, 'utf8');
      if (log.includes('Hot-reload watch session active')) { ready = true; break; }
      if (!alive(watch.pid) || /BUILD FAILED|Generated package file not found|Command failed|Signing.*failed/i.test(log)) {
        throw new Error(`热重载基线建立失败，详见 ${watchLog}`);
      }
      await sleep(500);
    }
    if (!ready) throw new Error(`建立基线超时，详见 ${watchLog}`);
    readDevHap(path.join(project, 'entry/build/dev/outputs/dev/entry-dev-signed.hap'));
    state.appPid = pid();
    if (!/^\d+$/.test(state.appPid)) throw new Error('Dev 包已安装，但应用未启动；请解锁设备后重新部署。');
    state.installed = installed();
    fs.writeFileSync(statePath, JSON.stringify(state), { mode: 0o600 });
    console.log(`Dev 基线已安装，${((performance.now() - started) / 1000).toFixed(2)} 秒。后续兼容的 UI 修改默认仅传补丁。`);
  } catch (error) {
    if (state?.watchPid && !state.installed) stopWatcher();
    throw error;
  } finally { fs.rmSync(lock, { recursive: true, force: true }); }
}

if (process.argv[1] && pathToFileURL(path.resolve(process.argv[1])).href === import.meta.url) {
  deploy().catch(error => { console.error(error.message); process.exitCode = 1; });
}
