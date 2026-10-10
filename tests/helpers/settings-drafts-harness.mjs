export function memorySettingsDrafts() {
  const values = new Map();
  return {
    configure() {}, async ready() {}, async flush() {},
    get: key => values.get(key), read: key => values.has(key) ? JSON.parse(values.get(key)) : undefined,
    snapshot: () => Object.fromEntries(values),
    keys: prefix => [...values.keys()].filter(key => key.startsWith(prefix)),
    put: (key, value) => values.set(key, value), remove: key => values.delete(key), reset: () => values.clear()
  };
}
