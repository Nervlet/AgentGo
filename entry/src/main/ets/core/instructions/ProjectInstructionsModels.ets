import { HostProfile } from '../ssh/HostProfile';
import { ProjectProfile, ProjectLocation } from '../workspace/WorkbenchModels';

export const MAX_PROJECT_INSTRUCTIONS_BYTES: number = 128 * 1024;
export interface ProjectInstructionsTarget { projectId: string; projectName: string; host: HostProfile; directory: string; }
export interface ProjectInstructionsDocument { path: string; content: string; revision: string; exists: boolean; }
export class ProjectInstructionsError extends Error {
  code: string;
  constructor(code: string, message: string) { super(message); this.name = 'ProjectInstructionsError'; this.code = code; }
}

export function instructionsContentBytes(content: string): number {
  if (typeof content !== 'string' || content.length > MAX_PROJECT_INSTRUCTIONS_BYTES) throw new ProjectInstructionsError('TOO_LARGE', 'AGENTS.md 不能超过 128 KiB');
  let bytes = 0;
  for (let index = 0; index < content.length; index++) {
    const code = content.charCodeAt(index);
    if (code === 0) throw new ProjectInstructionsError('INVALID_CONTENT', 'AGENTS.md 不能包含空字符');
    if (code <= 0x7f) bytes += 1;
    else if (code <= 0x7ff) bytes += 2;
    else if (code >= 0xd800 && code <= 0xdbff) {
      const low = content.charCodeAt(++index);
      if (!(low >= 0xdc00 && low <= 0xdfff)) throw new ProjectInstructionsError('INVALID_CONTENT', 'AGENTS.md 包含无效的 Unicode 字符');
      bytes += 4;
    } else {
      if (code >= 0xdc00 && code <= 0xdfff) throw new ProjectInstructionsError('INVALID_CONTENT', 'AGENTS.md 包含无效的 Unicode 字符');
      bytes += 3;
    }
    if (bytes > MAX_PROJECT_INSTRUCTIONS_BYTES) throw new ProjectInstructionsError('TOO_LARGE', 'AGENTS.md 不能超过 128 KiB');
  }
  return bytes;
}

export function validateInstructionsTarget(target: ProjectInstructionsTarget): ProjectInstructionsTarget {
  if (!target || typeof target.projectId !== 'string' || !/^[a-zA-Z0-9_-]{1,100}$/.test(target.projectId) ||
    !target.host || target.host.removed || typeof target.host.id !== 'string' || !target.host.id ||
    typeof target.directory !== 'string' || target.directory.length > 8192 || !/^(\/|~\/)/.test(target.directory) ||
    /[\u0000-\u001f\u007f]/.test(target.directory)) throw new ProjectInstructionsError('INVALID_TARGET', '项目未绑定有效的 SSH 机器和工作目录');
  return { projectId: target.projectId, projectName: target.projectName, directory: target.directory,
    host: { id: target.host.id, name: target.host.name, hostname: target.host.hostname, port: target.host.port,
      username: target.host.username, authentication: target.host.authentication, credentialId: target.host.credentialId, removed: target.host.removed } };
}

export function resolveInstructionsTarget(projects: ProjectProfile[], hosts: HostProfile[], projectId: string): ProjectInstructionsTarget {
  const project = projects.find((value: ProjectProfile) => value.id === projectId);
  if (!project) throw new ProjectInstructionsError('PROJECT_NOT_FOUND', '项目已不存在，请重新选择');
  const locations = project.locations.filter((value: ProjectLocation) => value.retired !== true);
  if (locations.length !== 1) throw new ProjectInstructionsError('INVALID_TARGET', '请先为项目绑定一台 SSH 机器和工作目录');
  const location = locations[0]; const host = hosts.find((value: HostProfile) => value.id === location.hostId && !value.removed);
  if (!host) throw new ProjectInstructionsError('HOST_NOT_FOUND', '项目绑定的 SSH 连接已不可用');
  return validateInstructionsTarget({ projectId, projectName: project.name, host, directory: location.directory });
}

export function instructionsTargetKey(target: ProjectInstructionsTarget): string {
  return JSON.stringify([target.projectId, target.host.id, target.host.hostname, target.host.port, target.host.username, target.directory]);
}
export function validateInstructionsRevision(revision: string): void {
  if (typeof revision !== 'string' || !/^(missing|sha256:[0-9a-f]{64})$/.test(revision))
    throw new ProjectInstructionsError('INVALID_REVISION', '请先读取当前 AGENTS.md，再保存修改');
}
export function copyInstructionsDocument(value: ProjectInstructionsDocument): ProjectInstructionsDocument {
  return { path: value.path, content: value.content, revision: value.revision, exists: value.exists };
}
