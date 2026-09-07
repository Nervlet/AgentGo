export type AuthenticationKind = 'password' | 'privateKey';

export interface HostProfile {
  id: string;
  name: string;
  hostname: string;
  port: number;
  username: string;
  authentication: AuthenticationKind;
  isDemo?: boolean;
}

export const SAMPLE_HOSTS: HostProfile[] = [
  {
    id: 'example',
    name: 'Example server',
    hostname: '192.168.1.100',
    port: 22,
    username: 'root',
    authentication: 'privateKey'
  }
];
