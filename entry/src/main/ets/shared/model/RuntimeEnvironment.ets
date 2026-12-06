import { BUNDLE_NAME } from 'BuildProfile';

// Both installed products may be debug builds. The package identity selects their remote environment.
function environmentForBundle(bundleName: string): string {
  return bundleName === 'com.nervlet.agentgo.dev' ? 'dev' : 'stable';
}
export const OPENHARMONY_FILES: string = '/data/storage/el2/base/files';
export const OPENHARMONY_CACHE: string = '/data/storage/el2/base/cache';
export const REMOTE_ENVIRONMENT: string = environmentForBundle(BUNDLE_NAME);
export function remoteAppDirectory(home: string): string {
  return home + (REMOTE_ENVIRONMENT === 'dev' ? '/.agentgo-dev' : '/.agentgo');
}
export const MACHINE_INSTRUCTIONS_PATH: string = REMOTE_ENVIRONMENT === 'dev'
  ? '~/.agentgo-dev/.pi/agent/AGENTS.md' : '~/.pi/agent/AGENTS.md';
