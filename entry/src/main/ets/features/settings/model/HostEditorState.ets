import { SettingsDrafts } from '../../../core/storage/SettingsDrafts';
import { hostRevision } from '../../../core/application/ApplicationHosts';
import { HostProfile, LocalHostEnvironment, parseHostProfile } from '../../../core/ssh/HostProfile';

interface HostDraft {
  name: string; address: string; username: string; port: string;
  authentication: 'privateKey' | 'password'; credentialId: string; revision: string; baseline: string;
}

/** Per-connection drafts survive child pages, navigation and restarts. */
@Observed
export class HostEditorState {
  id: string = '';
  localEnvironment?: LocalHostEnvironment;
  name: string = '';
  address: string = '';
  username: string = '';
  port: string = '22';
  authentication: 'privateKey' | 'password' = 'privateKey';
  credentialId: string = '';
  /** Native-only input. Never include it in a persisted draft or signature. */
  password: string = '';
  error: string = '';
  deleteConfirm: boolean = false;
  deleteBusy: boolean = false;
  revision: string = 'missing';
  saving: boolean = false;
  baseline: string = '';

  open(host?: HostProfile, preset?: LocalHostEnvironment, suggestedName: string = ''): void {
    if (this.baseline) this.keepDraft();
    this.password = '';
    this.revision = host ? hostRevision(host) : 'missing'; this.saving = false;
    this.id = host?.id ?? ''; this.localEnvironment = host?.localEnvironment ?? preset;
    this.name = host?.name ?? suggestedName;
    this.address = host?.hostname ?? (this.localEnvironment ? '127.0.0.1' : '');
    this.username = host?.username ?? (this.localEnvironment === 'hishell' ? 'ohos' : '');
    this.port = host ? host.port.toString() : this.localEnvironment === 'hishell' ? '8022' : this.localEnvironment === 'linux' ? '' : '22';
    this.authentication = host?.authentication ?? 'privateKey'; this.credentialId = host?.credentialId ?? '';
    if (this.localEnvironment === 'hishell') this.credentialId = '';
    this.error = ''; this.deleteConfirm = false; this.deleteBusy = false; this.baseline = this.signature();
    const draft = SettingsDrafts.read<HostDraft>(this.draftKey());
    if (draft) {
      this.name = draft.name; this.address = draft.address; this.username = draft.username; this.port = draft.port;
      this.authentication = draft.authentication; this.credentialId = draft.credentialId;
      this.revision = draft.revision; this.baseline = draft.baseline;
    }
  }
  private draftKey(): string { return 'hosts/draft/' + (this.id || (this.localEnvironment ? 'new-' + this.localEnvironment : 'new')); }
  keepDraft(): void {
    if (this.saving || this.deleteBusy) return;
    if (this.signature() === this.baseline) { this.clearDraft(); return; }
    const draft: HostDraft = { name: this.name, address: this.address, username: this.username, port: this.port,
      authentication: this.authentication, credentialId: this.credentialId, revision: this.revision, baseline: this.baseline };
    SettingsDrafts.put(this.draftKey(), JSON.stringify(draft));
  }
  clearDraft(): void { SettingsDrafts.remove(this.draftKey()); }
  signature(): string {
    return JSON.stringify([this.name, this.address, this.username, this.port, this.authentication, this.credentialId]);
  }
  dirty(): boolean { return this.signature() !== this.baseline || this.password.length > 0; }
  profile(): HostProfile {
    return parseHostProfile({ name: this.name, hostname: this.address, username: this.username, port: this.port,
      authentication: this.authentication, credentialId: this.credentialId, localEnvironment: this.localEnvironment },
      this.id || 'host-' + Date.now());
  }
  chooseAuthentication(kind: 'privateKey' | 'password'): void {
    if (this.localEnvironment === 'hishell' && kind !== 'privateKey') return;
    if (this.authentication !== kind) { this.credentialId = ''; this.password = ''; this.error = ''; }
    this.authentication = kind; this.keepDraft();
  }
}
