import { hostRevision } from '../../../core/application/ApplicationHosts';
import { HostProfile, parseHostProfile } from '../../../core/ssh/HostProfile';

/** One connection draft survives child credential pages and width changes. */
@Observed
export class HostEditorState {
  id: string = '';
  name: string = '';
  address: string = '';
  username: string = '';
  port: string = '22';
  authentication: 'privateKey' | 'password' = 'privateKey';
  credentialId: string = '';
  error: string = '';
  deleteConfirm: boolean = false;
  deleteBusy: boolean = false;
  revision: string = 'missing';
  saving: boolean = false;
  baseline: string = '';

  open(host?: HostProfile): void {
    this.revision = host ? hostRevision(host) : 'missing'; this.saving = false;
    this.id = host?.id ?? ''; this.name = host?.name ?? '';
    this.address = host?.hostname ?? ''; this.username = host?.username ?? '';
    this.port = host ? host.port.toString() : '22';
    this.authentication = host?.authentication ?? 'privateKey'; this.credentialId = host?.credentialId ?? '';
    this.error = ''; this.deleteConfirm = false; this.deleteBusy = false; this.baseline = this.signature();
  }
  signature(): string {
    return JSON.stringify([this.name, this.address, this.username, this.port, this.authentication, this.credentialId]);
  }
  dirty(): boolean { return this.signature() !== this.baseline; }
  profile(): HostProfile {
    return parseHostProfile({ name: this.name, hostname: this.address, username: this.username, port: this.port,
      authentication: this.authentication, credentialId: this.credentialId }, this.id || 'host-' + Date.now());
  }
  chooseAuthentication(kind: 'privateKey' | 'password'): void {
    if (this.authentication !== kind) this.credentialId = '';
    this.authentication = kind;
  }
}
