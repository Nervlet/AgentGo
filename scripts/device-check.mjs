#!/usr/bin/env node
/** Smoke-check a running app on a real device by control id: settings pages, an SSH connection test,
 * the session action sheet and rename dialog, screenshots and the app's error log. Never types or sends messages. */
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { spawnSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';
import { resolveToolchain } from './harmony-toolchain.mjs';

export const SETTINGS_PAGES = ['general', 'cloud-sync', 'connections', 'credentials', 'accounts', 'agents', 'mcp', 'network',
  'web-access', 'agent-browser', 'appearance', 'terminal'];
const SESSION_ROW = /^(?:recent-|pinned-)?task-session-/;
const CRASH = /jscrash|cppcrash|appfreeze|JS Crash|uncaught exception/i;

export function parseArgs(args) {
  const options = { bundle: 'com.nervlet.agentgo.dev', ability: 'EntryAbility', target: '', install: '', out: '', connection: true };
  for (let i = 0; i < args.length; i++) {
    const arg = args[i];
    if (arg === '--no-connection') { options.connection = false; continue; }
    const key = { '--target': 'target', '--install': 'install', '--out': 'out', '--bundle': 'bundle' }[arg];
    if (!key || !args[i + 1]) throw Error('Unknown or incomplete argument: ' + arg);
    options[key] = args[++i];
  }
  if (!options.target) throw Error('Usage: node scripts/device-check.mjs --target IP:PORT [--install HAP] [--out DIR] [--bundle NAME] [--no-connection]');
  options.out ||= path.join(os.tmpdir(), 'agentgo-device-check-' + new Date().toISOString().replace(/[:.]/g, '-'));
  return options;
}
/** Flattens a dumpLayout tree into nodes with ids and tap centers. */
export function layoutNodes(tree) {
  const nodes = [];
  const walk = node => {
    const a = node.attributes ?? {};
    const bounds = /^\[(\d+),(\d+)\]\[(\d+),(\d+)\]$/.exec(a.bounds ?? '');
    if (a.id && bounds) {
      const [x1, y1, x2, y2] = bounds.slice(1).map(Number);
      if (x2 > x1 && y2 > y1) nodes.push({ id: a.id, text: a.text ?? '', x: Math.round((x1 + x2) / 2), y: Math.round((y1 + y2) / 2) });
    }
    for (const child of node.children ?? []) walk(child);
  };
  walk(tree);
  return nodes;
}
export function appErrors(log, bundle) {
  const lines = log.split('\n').filter(line => line.includes(bundle) && /\s[EF]\s/.test(line));
  const counts = new Map();
  for (const line of lines) {
    const message = line.replace(/^.*?\s[EF]\s+/, '').replace(/\d+/g, '#').trim();
    counts.set(message, (counts.get(message) ?? 0) + 1);
  }
  return { crashes: log.split('\n').filter(line => CRASH.test(line) && line.includes(bundle)),
    errors: [...counts].sort((a, b) => b[1] - a[1]).map(([message, count]) => ({ message, count })) };
}

class Device {
  constructor(hdc, target, out) { this.hdc = hdc; this.target = target; this.out = out; this.shots = 0; }
  run(args, timeout = 60000) {
    const result = spawnSync(this.hdc, ['-t', this.target, ...args], { encoding: 'utf8', timeout, maxBuffer: 64 * 1024 * 1024 });
    if (result.error) throw result.error;
    return result.stdout ?? '';
  }
  shell(command, timeout) { return this.run(['shell', command], timeout); }
  layout() {
    this.shell('uitest dumpLayout -p /data/local/tmp/agentgo-check.json');
    const file = path.join(this.out, 'layout.json');
    this.run(['file', 'recv', '/data/local/tmp/agentgo-check.json', file]);
    return layoutNodes(JSON.parse(fs.readFileSync(file, 'utf8')));
  }
  find(match) { return this.layout().find(node => typeof match === 'string' ? node.id === match : match(node.id)); }
  tap(node) { this.shell(`uitest uiInput click ${node.x} ${node.y}`); }
  longPress(node) { this.shell(`uitest uiInput longClick ${node.x} ${node.y}`); }
  back() { this.shell('uitest uiInput keyEvent Back'); }
  screenshot(name) {
    const file = path.join(this.out, String(++this.shots).padStart(2, '0') + '-' + name + '.jpeg');
    this.shell('snapshot_display -f /data/local/tmp/agentgo-check.jpeg');
    this.run(['file', 'recv', '/data/local/tmp/agentgo-check.jpeg', file]);
    return file;
  }
}
const pause = ms => Atomics.wait(new Int32Array(new SharedArrayBuffer(4)), 0, 0, ms);

export function check(options) {
  const { sdk } = resolveToolchain();
  const hdc = path.join(sdk, 'default/openharmony/toolchains/hdc');
  fs.mkdirSync(options.out, { recursive: true });
  const connected = spawnSync(hdc, ['tconn', options.target], { encoding: 'utf8', timeout: 20000 });
  if (connected.error || !/Connect OK|already|connected/i.test(connected.stdout)) throw Error('Cannot connect to ' + options.target + ': ' + (connected.stdout || connected.error?.message || '').trim());
  const device = new Device(hdc, options.target, options.out);
  const results = [];
  const step = (name, body) => {
    try { const detail = body(); results.push({ name, ok: true, detail: detail ?? '' }); }
    catch (error) { results.push({ name, ok: false, detail: error.message, screenshot: device.screenshot('failed-' + name) }); }
  };
  const waitFor = (match, label, timeout = 8000) => {
    for (const started = Date.now(); Date.now() - started < timeout; pause(500)) { const node = device.find(match); if (node) return node; }
    throw Error('Not found: ' + label);
  };
  if (options.install) {
    const output = device.run(['install', '-r', options.install], 300000);
    if (!/install bundle successfully/.test(output)) throw Error('Install failed: ' + output.trim());
  }
  device.shell('hilog -r');
  device.shell(`aa start -b ${options.bundle} -a ${options.ability}`);
  pause(3000);
  // A locked screen or another foreground app must stop the run before any tap lands elsewhere.
  const home = waitFor(id => ['drawer-settings', 'project-sidebar-handle', 'settings-page', 'sidebar-primary-action'].includes(id), 'AgentGo workbench (is the phone unlocked?)');
  results.push({ name: 'launch', ok: true, detail: home.id, screenshot: device.screenshot('launch') });

  step('open-settings', () => {
    if (!device.find('settings-page')) {
      if (!device.find('drawer-settings')) device.tap(waitFor('project-sidebar-handle', 'sidebar handle'));
      device.tap(waitFor('drawer-settings', 'settings entry'));
    }
    waitFor('settings-page', 'settings page'); device.screenshot('settings');
  });
  for (const page of SETTINGS_PAGES) step('settings-' + page, () => {
    device.tap(waitFor('settings-' + page, 'settings row ' + page)); pause(1200);
    const shot = device.screenshot('settings-' + page);
    // Narrow windows push a detail page; wide windows keep the list beside it.
    if (!device.find('settings-' + page)) { device.back(); waitFor('settings-' + page, 'settings list after back'); }
    return path.basename(shot);
  });
  if (options.connection) step('connection-test', () => {
    device.tap(waitFor('settings-connections', 'connections row')); pause(1000);
    const host = waitFor(id => id.startsWith('settings-host-'), 'saved SSH connection');
    device.tap(host); device.tap(waitFor('host-test', 'connection test action'));
    waitFor('connection-page', 'connection page', 15000); pause(5000);
    const shot = device.screenshot('connection-test');
    device.back(); pause(800);
    if (!device.find('settings-page')) device.back();
    return host.id.slice('settings-host-'.length) + ' · ' + path.basename(shot);
  });
  step('exit-settings', () => {
    const exit = device.find('settings-exit');
    if (exit) device.tap(exit); else device.back();
    waitFor(id => SESSION_ROW.test(id) || id === 'drawer-settings' || id === 'project-sidebar-handle', 'workbench');
  });
  step('session-management', () => {
    if (!device.find(id => SESSION_ROW.test(id)) && device.find('project-sidebar-handle')) device.tap(device.find('project-sidebar-handle'));
    device.longPress(waitFor(id => SESSION_ROW.test(id), 'session row'));
    waitFor('session-action-sheet', 'session actions after long press');
    device.tap(waitFor(id => id.includes('session-menu-rename-'), 'rename menu item'));
    waitFor('management-name', 'session name editor');
    const shot = device.screenshot('session-management');
    device.tap(waitFor('management-revert-name', 'cancel rename'));
    return path.basename(shot);
  });
  const log = device.run(['shell', 'hilog -x'], 60000);
  fs.writeFileSync(path.join(options.out, 'hilog.txt'), log);
  const errors = appErrors(log, options.bundle);
  results.push({ name: 'log', ok: errors.crashes.length === 0, detail: errors.crashes.length ? errors.crashes.slice(0, 5).join('\n') :
    errors.errors.slice(0, 8).map(item => `${item.count}× ${item.message.slice(0, 140)}`).join('\n') || 'no app errors' });
  fs.writeFileSync(path.join(options.out, 'report.json'), JSON.stringify(results, null, 2) + '\n');
  return results;
}

if (process.argv[1] && path.resolve(process.argv[1]) === fileURLToPath(import.meta.url)) {
  try {
    const options = parseArgs(process.argv.slice(2));
    const results = check(options);
    for (const item of results) console.log(`${item.ok ? 'PASS' : 'FAIL'} ${item.name}${item.detail ? ' — ' + item.detail.replace(/\n/g, '\n       ') : ''}`);
    console.log('Screenshots and logs: ' + options.out);
    process.exitCode = results.every(item => item.ok) ? 0 : 1;
  } catch (error) { console.error('Device check stopped: ' + error.message); process.exitCode = 1; }
}
