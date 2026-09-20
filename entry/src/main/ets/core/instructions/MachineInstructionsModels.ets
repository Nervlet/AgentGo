import { HostProfile } from '../ssh/HostProfile';

export const MAX_MACHINE_INSTRUCTIONS_BYTES: number = 128 * 1024;
export interface MachineInstructionsTarget { targetId: string; targetName: string; host?: HostProfile; }
export interface MachineInstructionsDocument { path: string; content: string; revision: string; exists: boolean; }
export class MachineInstructionsError extends Error {
  code: string;
  constructor(code: string, message: string) { super(message); this.name = 'MachineInstructionsError'; this.code = code; }
}

export function instructionsContentBytes(content: string): number {
  if (typeof content !== 'string' || content.length > MAX_MACHINE_INSTRUCTIONS_BYTES) throw new MachineInstructionsError('TOO_LARGE', 'AGENTS.md 不能超过 128 KiB');
  let bytes = 0;
  for (let index = 0; index < content.length; index++) {
    const code = content.charCodeAt(index);
    if (code === 0) throw new MachineInstructionsError('INVALID_CONTENT', 'AGENTS.md 不能包含空字符');
    if (code <= 0x7f) bytes += 1;
    else if (code <= 0x7ff) bytes += 2;
    else if (code >= 0xd800 && code <= 0xdbff) {
      const low = content.charCodeAt(++index);
      if (!(low >= 0xdc00 && low <= 0xdfff)) throw new MachineInstructionsError('INVALID_CONTENT', 'AGENTS.md 包含无效的 Unicode 字符');
      bytes += 4;
    } else {
      if (code >= 0xdc00 && code <= 0xdfff) throw new MachineInstructionsError('INVALID_CONTENT', 'AGENTS.md 包含无效的 Unicode 字符');
      bytes += 3;
    }
    if (bytes > MAX_MACHINE_INSTRUCTIONS_BYTES) throw new MachineInstructionsError('TOO_LARGE', 'AGENTS.md 不能超过 128 KiB');
  }
  return bytes;
}

export function validateInstructionsTarget(target: MachineInstructionsTarget): MachineInstructionsTarget {
  if (target?.targetId === 'local' && !target.host) return { targetId: 'local', targetName: '本机 · AgentGo' };
  const host = target?.host;
  if (!target || !host || host.removed || target.targetId === 'local' || target.targetId !== host.id ||
    typeof host.id !== 'string' || !/^[a-zA-Z0-9_-]{1,100}$/.test(host.id) || !host.hostname || !host.username ||
    !Number.isInteger(host.port) || host.port < 1 || host.port > 65535)
    throw new MachineInstructionsError('INVALID_TARGET', '请选择有效的 SSH 机器');
  return { targetId: host.id, targetName: host.name,
    host: { id: host.id, name: host.name, hostname: host.hostname, port: host.port,
      username: host.username, authentication: host.authentication, credentialId: host.credentialId, removed: host.removed } };
}

export function resolveInstructionsTarget(hosts: HostProfile[], targetId: string): MachineInstructionsTarget {
  if (targetId === 'local') return validateInstructionsTarget({ targetId, targetName: '本机 · AgentGo' });
  const host = hosts.find((value: HostProfile) => value.id === targetId && !value.removed);
  if (!host) throw new MachineInstructionsError('HOST_NOT_FOUND', 'SSH 机器已不存在或不可用，请重新选择');
  return validateInstructionsTarget({ targetId, targetName: host.name, host });
}

export function instructionsTargetKey(target: MachineInstructionsTarget): string {
  return target.host ? JSON.stringify([target.host.hostname, target.host.port, target.host.username]) : 'local';
}
export function validateInstructionsRevision(revision: string): void {
  if (typeof revision !== 'string' || !/^(missing|sha256:[0-9a-f]{64})$/.test(revision))
    throw new MachineInstructionsError('INVALID_REVISION', '请先读取当前 AGENTS.md，再保存修改');
}
export function copyInstructionsDocument(value: MachineInstructionsDocument): MachineInstructionsDocument {
  return { path: value.path, content: value.content, revision: value.revision, exists: value.exists };
}

/** Cancels only the caller's read, never another reader or a committed write. */
export class InstructionsReadCancellation {
  private cancelled: boolean = false;
  private listeners: Set<() => void> = new Set<() => void>();
  cancel(): void {
    if (this.cancelled) return;
    this.cancelled = true;
    this.listeners.forEach((listener: () => void): void => { try { listener(); } catch (_) {} });
    this.listeners.clear();
  }
  check(): void {
    if (this.cancelled) throw new MachineInstructionsError('CANCELLED', '已取消读取机器指令');
  }
  subscribe(listener: () => void): () => void {
    if (this.cancelled) listener(); else this.listeners.add(listener);
    return (): void => { this.listeners.delete(listener); };
  }
}
