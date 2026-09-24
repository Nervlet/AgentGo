export class RemoteError extends Error {
  constructor(code, message) { super(message); this.name = 'RemoteError'; this.code = code; }
}
export function fail(code, message) { throw new RemoteError(code, message); }
export function publicError(error) {
  if (error instanceof RemoteError) return { code: error.code, message: error.message };
  return { code: 'INTERNAL_ERROR', message: '远端处理失败，请重试或查看运行状态。' };
}
export function text(value, name, max = 1000) {
  if (typeof value !== 'string' || !value.trim() || value.length > max || value.includes('\0'))
    fail('INVALID_ARGUMENT', name + ' 无效');
  return value;
}
export function identifier(value, name = 'sessionId') {
  if (typeof value !== 'string' || !/^[A-Za-z0-9_-]{1,100}$/.test(value)) fail('INVALID_ARGUMENT', name + ' 无效');
  return value;
}
export function cursor(value) {
  if (!Number.isSafeInteger(value) || value < 0) fail('INVALID_ARGUMENT', '事件游标无效');
  return value;
}
