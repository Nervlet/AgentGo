/** Current wire fixtures. Explicit fields override defaults, including malformed values in rejection tests. */
export function messageEventData(type, data = {}) {
  if (type === 'message.delta') return { contentIndex: 0, contentType: 'text', ...data };
  if (type === 'message.completed') return { content: data.text ? [{ type: 'text', text: data.text }] : [], status: 'completed', ...data };
  return data;
}
