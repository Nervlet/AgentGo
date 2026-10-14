import { localized } from '../../shared/i18n/Localization';
import { common } from '@kit.AbilityKit';
import { nativeSshForwardTransport } from '../ssh/SshCore';
import { SshDataTransport, SshDataSnapshot, SshForwardTransport } from '../ssh/SshDataTransport';
import { SshExecChannel } from '../ssh/SshExecChannel';
import { SshConnectionState } from '../ssh/SshConnectionState';
import { KnownHostsStore } from '../ssh/KnownHostsStore';
import { CredentialRuntime } from '../credentials/CredentialRuntime';
import { readSettingsFile, writeSettingsFile } from '../storage/SettingsFile';
import { PortForwarding, PortForwardRule, PortForwardStorage } from './PortForwarding';

class ForwardTransport implements SshDataTransport {
  private rule: PortForwardRule;
  private transport: SshForwardTransport = nativeSshForwardTransport();
  constructor(rule: PortForwardRule) { this.rule = rule; }
  createExec(hostname: string, port: number, _command: string): number {
    return this.transport.createForward(hostname, port, this.rule.direction, this.rule.bindAddress,
      this.rule.listenPort, this.rule.targetHost, this.rule.targetPort);
  }
  createUpload(_hostname: string, _port: number, _path: string, _mode: number, _offset: number): number { return 0; }
  pollData(id: number): SshDataSnapshot { return this.transport.pollData(id); }
  trust(id: number, fingerprint: string): boolean { return this.transport.trust(id, fingerprint); }
  authenticate(id: number, username: string, kind: string, secret: string, passphrase: string): boolean {
    return this.transport.authenticate(id, username, kind, secret, passphrase);
  }
  writeBytes(_id: number, _data: ArrayBuffer): boolean { return false; }
  finishInput(_id: number): boolean { return false; }
  close(id: number): boolean { return this.transport.close(id); }
}
class ForwardStorage implements PortForwardStorage {
  private path: string;
  constructor(context: common.UIAbilityContext) { this.path = context.filesDir + '/port-forwards-v1.json'; }
  load(): PortForwardRule[] { const text = readSettingsFile(this.path, 128 * 1024); return text ? JSON.parse(text) as PortForwardRule[] : []; }
  save(rules: PortForwardRule[]): void { writeSettingsFile(this.path, JSON.stringify(rules)); }
}
export class PortForwardRuntime {
  private static instance?: PortForwarding;
  static configure(context: common.UIAbilityContext, requireAccess: () => void): void {
    if (PortForwardRuntime.instance) return;
    const trust = new KnownHostsStore(context);
    PortForwardRuntime.instance = new PortForwarding(new ForwardStorage(context),
      (rule: PortForwardRule, listener: (state: SshConnectionState) => void): SshExecChannel =>
        new SshExecChannel(new ForwardTransport(rule), trust, CredentialRuntime.connections(), listener), requireAccess);
  }
  static manager(): PortForwarding {
    if (!PortForwardRuntime.instance) throw new Error(localized($r('app.string.workspace_port_forwarding_is_not_ready')));
    return PortForwardRuntime.instance;
  }
  static foreground(active: boolean): void { PortForwardRuntime.instance?.foreground(active); }
  static dispose(): void { PortForwardRuntime.instance?.dispose(); PortForwardRuntime.instance = undefined; }
}
