/** Card router parameters arrive as JSON; pet restores supply direct Want parameters. */
function cardParameters(parameters?: Record<string, Object>): Record<string, Object> {
  const encoded = parameters?.['params'];
  if (typeof encoded !== 'string' || encoded.length > 2048) return {};
  try {
    const value = JSON.parse(encoded) as Record<string, Object>;
    return value && typeof value === 'object' && !Array.isArray(value) ? value : {};
  } catch (_) { return {}; }
}
/** External wants select only an existing task; they never contain a prompt or an executable action. */
export function taskSurfaceRequestId(parameters?: Record<string, Object>): string {
  const value = parameters?.['taskSurfaceTaskId'] ?? cardParameters(parameters)['taskSurfaceTaskId'];
  return typeof value === 'string' && /^[A-Za-z0-9_-]{1,160}$/.test(value) ? value : '';
}
export function taskSurfaceEditRequestId(parameters?: Record<string, Object>): string {
  const value = parameters?.['taskSurfaceEditFormId'] ?? cardParameters(parameters)['taskSurfaceEditFormId'] ??
    (parameters?.['params'] === undefined ? parameters?.['formId'] : undefined);
  return typeof value === 'string' && /^[0-9]{1,32}$/.test(value) ? value : '';
}

export function taskSurfaceListRequest(parameters?: Record<string, Object>): string {
  const value = parameters?.['taskSurfaceList'] ?? cardParameters(parameters)['taskSurfaceList'];
  return typeof value === 'string' && (value === 'pinned' || value === 'recent') ? value : '';
}
export function taskCardRefreshRequest(message: string): string {
  if (typeof message !== 'string' || message.length > 2048) return '';
  try {
    const value = JSON.parse(message) as Record<string, Object>;
    const id = value?.['formId'];
    return typeof id === 'string' && /^[0-9]{1,32}$/.test(id) ? id : '';
  } catch (_) { return ''; }
}
