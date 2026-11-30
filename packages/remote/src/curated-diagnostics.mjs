import { randomUUID } from 'node:crypto';

export const CURATED_FAILURE_STAGES = ['prepare', 'files', 'dependencies', 'download-browser', 'extract-browser', 'verify', 'activate'];
const codes = new Set(['PLUGIN_DOWNLOAD_FAILED', 'PLUGIN_INTEGRITY_FAILED', 'DEPENDENCY_INSTALL_FAILED', 'BROWSER_COMMAND_FAILED', 'PLUGIN_LOCK_INVALID', 'PLUGIN_PLATFORM_UNSUPPORTED', 'BROWSER_ROOT_SANDBOX']);
const networkCodes = new Set(['ETIMEDOUT', 'ECONNRESET', 'ECONNREFUSED', 'ENOTFOUND', 'EAI_AGAIN', 'ENETUNREACH', 'EHOSTUNREACH', 'EPIPE', 'CERT_HAS_EXPIRED', 'UNABLE_TO_VERIFY_LEAF_SIGNATURE']);
export function curatedErrorCode(error, stage = 'prepare') {
  let cause = error;
  for (let depth = 0; cause && depth < 5; depth++, cause = cause.cause) {
    const code = cause.code ?? cause.message;
    if (codes.has(code)) return code;
    if (networkCodes.has(code) || typeof code === 'string' && code.startsWith('UND_ERR_') || cause.name === 'TimeoutError') return 'PLUGIN_NETWORK_FAILED';
    if (code === 'ENOSPC' || code === 'EDQUOT') return 'PLUGIN_STORAGE_FULL';
    if (code === 'EACCES' || code === 'EPERM') return 'PLUGIN_PERMISSION_FAILED';
    if (code === 'ENOENT') return ['dependencies', 'extract-browser', 'verify'].includes(stage) ? 'PLUGIN_COMMAND_MISSING' : 'PLUGIN_RESOURCE_MISSING';
  }
  return 'PLUGIN_OPERATION_FAILED';
}
const messages = {
  PLUGIN_INTEGRITY_FAILED: '下载校验失败，现有插件保留', PLUGIN_DOWNLOAD_FAILED: '下载失败，请检查网络后重试',
  PLUGIN_NETWORK_FAILED: '下载或代理连接失败，请检查所选机器的网络后重试',
  DEPENDENCY_INSTALL_FAILED: '依赖安装或启动检查失败，请检查解压工具和浏览器系统库；现有插件保留',
  BROWSER_COMMAND_FAILED: '浏览器启动检查失败，请核对系统库和沙箱设置', PLUGIN_LOCK_INVALID: '插件依赖清单校验失败，请重新安装 Runtime',
  PLUGIN_PLATFORM_UNSUPPORTED: 'Plugins support macOS ARM64 and Linux x64 / ARM64 (glibc).',
  PLUGIN_COMMAND_MISSING: '安装所需的工具不可用，请检查解压工具和运行环境',
  PLUGIN_RESOURCE_MISSING: '插件安装资源缺失，请检查运行包后重试', PLUGIN_STORAGE_FULL: '插件目录可用空间不足，请清理空间后重试',
  PLUGIN_PERMISSION_FAILED: '插件目录或安装工具权限不足，请核对权限后重试',
  BROWSER_ROOT_SANDBOX: '请使用普通 SSH 用户，或允许浏览器无沙箱运行后重试',
  PLUGIN_OPERATION_FAILED: '插件操作失败，现有插件和配置保留'
};
const labels = { prepare: '准备网络', files: '准备资源',
  dependencies: '安装依赖', 'download-browser': '下载浏览器', 'extract-browser': '解压浏览器', verify: '检查启动', activate: '启用插件' };
export function curatedErrorMessage(error, stage) {
  const code = curatedErrorCode(error, stage);
  if (code === 'PLUGIN_PLATFORM_UNSUPPORTED') return messages[code];
  return messages[code] + (stage && labels[stage] ? `（${labels[stage]}；${code}）` : '');
}
/** Persist only closed technical fields. Original messages, causes, stderr and paths are never retained here. */
export function curatedFailure(error, stage = 'prepare') {
  stage = CURATED_FAILURE_STAGES.includes(stage) ? stage : 'prepare';
  return { id: randomUUID(), code: curatedErrorCode(error, stage), stage, occurredAt: Date.now(), platform: process.platform + '-' + process.arch };
}
