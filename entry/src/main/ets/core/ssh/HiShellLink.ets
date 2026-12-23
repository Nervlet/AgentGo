import { common } from '@kit.AbilityKit';
import { fileIo as fs, picker } from '@kit.CoreFileKit';
import { util } from '@kit.ArkTS';
import { cryptoFramework } from '@kit.CryptoArchitectureKit';
import { deviceInfo } from '@kit.BasicServicesKit';
import sshCore from 'libssh_core.so';
import { CredentialRecord, CredentialStorage } from '../credentials/Credential';
import { HuksCredentialCipher } from '../credentials/HuksCredentialCipher';
import { readSettingsFile, writeSettingsFile } from '../storage/SettingsFile';
import { REMOTE_ENVIRONMENT } from '../../shared/model/RuntimeEnvironment';
import { localized } from '../../shared/i18n/Localization';

const DEV: boolean = REMOTE_ENVIRONMENT === 'dev';
const PORT: number = DEV ? 49187 : 49188;
const ALIAS: string = 'agentgo.hishell.v1';
const NAME: string = DEV ? 'AgentGo-Dev-HiShell.sh' : 'AgentGo-HiShell.sh';
interface LinkRecord extends CredentialRecord { uri?: string; candidate?: CredentialRecord; }
interface ScriptMessages { waiting: string; ready: string; busy: string; missing: string; failed: string; }
type LinkStatus = 'waiting' | 'running' | 'stopped' | 'unpaired';

// Neither record enters the host profile or the synced vault.
class LinkStorage implements CredentialStorage {
  path: string;
  constructor(context: common.UIAbilityContext) { this.path = context.filesDir + '/hishell-link.json'; }
  load(pending: boolean): LinkRecord | undefined {
    const data = readSettingsFile(this.path + (pending ? '.pending' : ''), 16384);
    return data ? JSON.parse(data) as LinkRecord : undefined;
  }
  async read(): Promise<CredentialRecord[]> {
    const record = this.load(false) ?? this.load(true);
    return record ? [record] : [];
  }
  async write(records: CredentialRecord[]): Promise<void> { writeSettingsFile(this.path, JSON.stringify(records[0])); }
}

// Read the bundled module from the heredoc once. Only return the prompt after the
// detached listener has bound its port. No source, secret or log files in Downloads.
const LAUNCHER: string = [
  'const child = require("node:child_process").spawn(process.execPath, ["--input-type=module", "-"], {',
  '  detached:true, stdio:["pipe","ignore","ignore","ipc"] });',
  'const timer = setTimeout(() => child.kill(), 15000);',
  'child.once("error", () => process.exit(1));',
  'child.once("exit", () => process.exit(1));',
  'child.stdin.on("error", () => child.kill());',
  'child.once("message", msg => {',
  '  clearTimeout(timer); console.log(msg.text); process.exitCode = msg.ok ? 0 : 1;',
  '  if (child.connected) child.disconnect(); child.unref();',
  '});',
  'child.stdin.end(require("node:fs").readFileSync(0));'
].join('\n');

export class HiShellLink {
  private static storage?: LinkStorage;
  private static cipher?: HuksCredentialCipher;
  private static checking?: Promise<LinkStatus>;

  static configure(context: common.UIAbilityContext): void {
    if (HiShellLink.storage || (deviceInfo.deviceType !== '2in1' && deviceInfo.deviceType !== 'pc')) return;
    HiShellLink.storage = new LinkStorage(context);
    HiShellLink.cipher = new HuksCredentialCipher(HiShellLink.storage, ALIAS);
  }
  static paired(): boolean {
    return !!HiShellLink.storage && fs.accessSync(HiShellLink.storage.path);
  }
  static pending(): boolean {
    return !!HiShellLink.storage && fs.accessSync(HiShellLink.storage.path + '.pending');
  }
  static scriptUri(): string {
    try { return HiShellLink.storage?.load(HiShellLink.pending())?.uri ?? ''; }
    catch (_) { return ''; }
  }
  static command(): string {
    const uri = HiShellLink.scriptUri();
    if (!uri) return '';
    let path: string;
    try { path = decodeURIComponent(uri.replace(/^file:\/\/docs/, '')); }
    catch (_) { return ''; }
    const prefix = '/storage/Users/currentUser/';
    if (!path.startsWith(prefix) || /[\x00-\x1f\x7f]/.test(path) || path.split('/').includes('..')) return '';
    return 'sh ~/' + "'" + path.slice(prefix.length).split("'").join("'\\''") + "'";
  }
  static async open(mode: string, target: string, offset: number): Promise<number> {
    if (HiShellLink.pending() && !HiShellLink.paired()) await HiShellLink.check();
    const record = HiShellLink.storage?.load(false);
    if (!record || !HiShellLink.cipher) throw new Error(localized($r('app.string.settings_hishell_not_paired')));
    return sshCore.createHiShell(PORT, await HiShellLink.cipher.open(record), mode, target, offset);
  }

  private static async request(mode: string, target: string, key: string): Promise<string> {
    const handle = sshCore.createHiShell(PORT, key, mode, target, 0);
    const failed = new Error(localized($r('app.string.workspace_native_hishell_pair_error')));
    if (!handle) throw failed;
    try {
      const deadline = Date.now() + 10000;
      let value = '';
      const base64 = new util.Base64Helper();
      while (Date.now() < deadline) {
        const result = sshCore.pollData(handle);
        if (result.phase === 'error') {
          if (result.message === '[AGENTGO_NATIVE:workspace_native_hishell_offline]') return 'offline';
          throw failed;
        }
        if (result.stdoutBase64) value += util.TextDecoder.create('utf-8').decodeToString(base64.decodeSync(result.stdoutBase64));
        if (value.length > 344) throw failed;
        if (result.phase === 'closed') {
          if (result.exitCode !== 0) throw failed;
          return value;
        }
        await new Promise<void>(resolve => setTimeout(resolve, 50));
      }
      throw failed;
    } finally { sshCore.close(handle); }
  }

  static async stop(): Promise<void> {
    const record = HiShellLink.storage?.load(false);
    if (!record?.uri || !HiShellLink.cipher) return;
    await HiShellLink.request('control', 'stop', await HiShellLink.cipher.open(record));
  }
  static check(): Promise<LinkStatus> {
    if (!HiShellLink.checking) {
      HiShellLink.checking = HiShellLink.refresh().finally(() => { HiShellLink.checking = undefined; });
    }
    return HiShellLink.checking;
  }
  private static async refresh(): Promise<LinkStatus> {
    const storage = HiShellLink.storage;
    const cipher = HiShellLink.cipher;
    if (!storage || !cipher) return 'unpaired';
    const pending = storage.load(true);
    if (!pending) {
      const active = storage.load(false);
      if (!active) return 'unpaired';
      const key = await cipher.open(active);
      const status = active.uri ? await HiShellLink.request('control', 'status', key) : await HiShellLink.request('exec', ':', key);
      return status === 'offline' ? 'stopped' : 'running';
    }
    const id = pending.info.id;
    // An interrupted confirmation may already have committed on the HiShell side.
    if (pending.candidate) {
      const key = await cipher.open(pending.candidate);
      const status = await HiShellLink.request('control', 'status', key).catch(() => 'retry');
      if (status === 'offline') return 'waiting';
      if (status === '') return HiShellLink.confirm(storage, id, pending.candidate);
    }
    const envelope = await HiShellLink.request('pair', '', id.replace(/-/g, ''));
    if (envelope === 'offline') return 'waiting';
    const base64 = new util.Base64Helper();
    const generator = cryptoFramework.createAsyKeyGenerator('RSA2048');
    const bytes = base64.decodeSync(await cipher.open(pending));
    try {
      const pair = await generator.convertKey(null, { data: bytes });
      const rsa = cryptoFramework.createCipher('RSA2048|PKCS1_OAEP|SHA256|MGF1_SHA256');
      await rsa.init(cryptoFramework.CryptoMode.DECRYPT_MODE, pair.priKey, null);
      const clear = await rsa.doFinal({ data: base64.decodeSync(envelope) });
      const key = util.TextDecoder.create('utf-8').decodeToString(clear.data);
      clear.data.fill(0);
      if (!/^[0-9a-f]{64}$/.test(key)) throw new Error(localized($r('app.string.workspace_native_hishell_pair_error')));
      const active = await HiShellLink.seal(storage.load(false)?.info.id ?? id, key, pending.uri!);
      if (storage.load(true)?.info.id !== id) return 'waiting';
      pending.candidate = active;
      writeSettingsFile(storage.path + '.pending', JSON.stringify(pending));
      if (await HiShellLink.request('control', 'status', key) !== '') return 'waiting';
      return HiShellLink.confirm(storage, id, active);
    } finally { bytes.fill(0); }
  }

  private static async confirm(storage: LinkStorage, id: string, active: CredentialRecord): Promise<LinkStatus> {
    if (storage.load(true)?.info.id !== id) return 'waiting';
    await storage.write([active]);
    if (storage.load(true)?.info.id === id) fs.unlinkSync(storage.path + '.pending');
    return 'running';
  }

  static async cancelExport(): Promise<void> {
    const storage = HiShellLink.storage;
    const pending = storage?.load(true);
    if (!storage || !pending) return;
    if (pending.candidate && HiShellLink.checking) await HiShellLink.checking.catch(() => {});
    if (storage.load(true)?.info.id === pending.info.id) fs.unlinkSync(storage.path + '.pending');
  }
  private static async seal(id: string, value: string, uri: string): Promise<LinkRecord> {
    const sealed = await HiShellLink.cipher!.seal(id, value);
    return { uri, nonce: sealed.nonce, ciphertext: sealed.ciphertext,
      info: { id, name: 'HiShell', kind: 'pluginToken', deviceOnly: true, algorithm: '', fingerprint: '',
        publicKey: '', encryptedKey: false, createdAt: Date.now() } };
  }

  static async exportScript(context: common.UIAbilityContext, reuse: boolean = false): Promise<boolean> {
    const storage = HiShellLink.storage;
    if (!storage || (HiShellLink.pending() && reuse)) return false;
    const current = storage.load(false);
    const active = reuse ? current : undefined;
    if (reuse && !active) return false;
    const uris = await new picker.DocumentViewPicker(context).save({ newFileNames: [NAME] });
    if (!uris.length) return false;
    const source = util.TextDecoder.create('utf-8').decodeToString(context.resourceManager.getRawFileContentSync('agentgo-hishell.mjs'));
    const messages: ScriptMessages = {
      waiting: localized($r('app.string.settings_hishell_waiting')), ready: localized($r('app.string.settings_hishell_running')),
      busy: localized($r('app.string.settings_hishell_busy')), missing: localized($r('app.string.settings_hishell_missing')),
      failed: localized($r('app.string.settings_hishell_failed'))
    };
    let id = '';
    let publicKey = '';
    let pending: LinkRecord | undefined = undefined;
    if (!active) {
      const pair = await cryptoFramework.createAsyKeyGenerator('RSA2048').generateKeyPair();
      id = util.generateRandomUUID(true);
      const base64 = new util.Base64Helper();
      publicKey = base64.encodeToStringSync(pair.pubKey.getEncoded().data);
      const bytes = pair.priKey.getEncoded().data;
      try { pending = await HiShellLink.seal(id, base64.encodeToStringSync(bytes), uris[0]); }
      finally { bytes.fill(0); }
    }
    // Independent installations must never claim each other's HiShell credentials.
    // Only an explicit re-pair reuses the current installation's state file.
    const scope = current?.info.id ?? id;
    const suffix = scope === ALIAS ? '' : '.' + scope;
    if (suffix && !/^\.[0-9a-f-]{36}$/i.test(suffix)) throw new Error(localized($r('app.string.workspace_native_hishell_pair_error')));
    const state = '/data/storage/el2/base/files/' + (DEV ? '.agentgo-dev-hishell' : '.agentgo-hishell') + suffix + '.json';
    const script = [
      '#!/bin/sh', 'export PATH="$HOME/.harmonybrew/bin:$PATH"', 'export TMPDIR=/data/storage/el2/base/cache',
      'exec "$HOME/.harmonybrew/bin/node" -e \'' + LAUNCHER + '\' <<\'AGENTGO_HISHELL\'',
      source, 'const messages=' + JSON.stringify(messages) + ';',
      'serve({port:' + PORT + ',state:' + JSON.stringify(state) + ',id:"' + id + '",publicKey:"' + publicKey + '",',
      'notify(event){if(process.connected) process.send({text:messages[event],ok:event==="waiting"||event==="ready"})}});', 'AGENTGO_HISHELL', ''
    ].join('\n');
    const bytes = new util.TextEncoder().encodeInto(script);
    const file = await fs.open(uris[0], fs.OpenMode.WRITE_ONLY);
    try {
      if (!uris[0].endsWith('.sh') || fs.statSync(file.fd).size !== 0) throw new Error(localized($r('app.string.settings_hishell_new_file')));
      if (await fs.write(file.fd, bytes.buffer as ArrayBuffer) !== bytes.length) throw new Error(localized($r('app.string.workspace_save_incomplete')));
      await fs.fsync(file.fd);
    } finally { await fs.close(file); }
    if (active) {
      // Re-export only the launcher. Keep the existing sealed credential unchanged.
      active.uri = uris[0];
      await storage.write([active]);
    } else {
      writeSettingsFile(storage.path + '.pending', JSON.stringify(pending));
    }
    return true;
  }
}
