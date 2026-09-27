import { BUNDLE_NAME } from 'BuildProfile';

// Both installed products may be debug builds. The package identity selects their remote environment.
export const REMOTE_ENVIRONMENT: string = BUNDLE_NAME === 'com.nervlet.agentgo.dev' ? 'dev' : 'stable';
export function remoteAppDirectory(home: string): string {
  return home + (REMOTE_ENVIRONMENT === 'dev' ? '/.agentgo-dev' : '/.agentgo');
}
export const MACHINE_INSTRUCTIONS_PATH: string = REMOTE_ENVIRONMENT === 'dev'
  ? '~/.agentgo-dev/.pi/agent/AGENTS.md' : '~/.pi/agent/AGENTS.md';
