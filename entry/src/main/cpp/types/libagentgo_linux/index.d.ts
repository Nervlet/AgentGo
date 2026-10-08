export const request: (path: string, channel: string, payload: string) => Promise<string>;
export const start: (options: string) => void;
export const state: () => string;
export const lastError: () => string;
export interface LinuxTerminalSnapshot { output: ArrayBuffer; closed: boolean; }
export const terminalOpen: (path: string) => number;
export const terminalPoll: (id: number) => LinuxTerminalSnapshot;
export const terminalWrite: (id: number, bytes: ArrayBuffer) => boolean;
export const terminalClose: (id: number) => void;
