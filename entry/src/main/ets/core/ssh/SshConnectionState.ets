export interface SshConnectionState {
  /** Original native-authored message token, retained for locale changes. */
  nativeMessage?: string;
  phase: string; message: string; fingerprint: string; previousFingerprint: string; keyType: string; generation: number;
  hostId?: string; credentialId?: string; credentialKind?: string; credentialBusy?: boolean;
  /** Data channels distinguish automatic authentication from trust/credential work requiring the user. */
  requiresInteraction?: boolean;
}
