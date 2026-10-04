// Pure metadata adapters. Execution and authorization belong to the App service;
// exporting an MCP-shaped description does not start or implement an MCP server.
const scopes = new Set(['app', 'target', 'project', 'session']);
const propertyFields = new Set(['type', 'description', 'enum', 'minLength', 'maxLength', 'pattern', 'minimum', 'maximum', 'items', 'minItems', 'maxItems']);
const clone = value => JSON.parse(JSON.stringify(value));
const object = value => value !== null && typeof value === 'object' && !Array.isArray(value);
const nonempty = value => typeof value === 'string' && value.trim().length > 0;

export function validateCapabilityManifest(manifest) {
  if (!object(manifest) || manifest.schemaVersion !== 1 || !Array.isArray(manifest.capabilities) || !manifest.capabilities.length ||
    Object.keys(manifest).some(key => !['schemaVersion', 'capabilities'].includes(key))) throw Error('Invalid application capability manifest');
  const names = new Set();
  for (const capability of manifest.capabilities) {
    if (!object(capability) || !/^[a-z][a-z0-9_]{0,79}$/.test(capability.name ?? '') || names.has(capability.name) ||
      !['core','sessions','projects','models','plugins','instructions','settings','mcp','files'].includes(capability.group) || !nonempty(capability.description) || !scopes.has(capability.scope) || typeof capability.readOnly !== 'boolean' ||
      Object.keys(capability).some(key => !['name', 'description', 'scope', 'readOnly', 'inputSchema', 'group'].includes(key))) throw Error('Invalid or duplicate application capability');
    names.add(capability.name);
    const schema = capability.inputSchema;
    if (!object(schema) || schema.type !== 'object' || !object(schema.properties) || schema.additionalProperties !== false ||
      !Array.isArray(schema.required) || new Set(schema.required).size !== schema.required.length ||
      schema.required.some(key => typeof key !== 'string' || !Object.hasOwn(schema.properties, key)) ||
      Object.keys(schema).some(key => !['type', 'properties', 'required', 'additionalProperties'].includes(key))) throw Error('Invalid capability input schema: ' + capability.name);
    for (const [key, property] of Object.entries(schema.properties)) {
      if (!/^[a-zA-Z][a-zA-Z0-9]*$/.test(key) || !object(property) || !['string', 'boolean', 'integer', 'array'].includes(property.type) ||
        Object.keys(property).some(field => !propertyFields.has(field)) ||
        (property.description !== undefined && !nonempty(property.description))) throw Error('Invalid flat capability property: ' + capability.name + '.' + key);
      if (property.type === 'array' && (property.items?.type !== 'string' || property.items.minLength !== 1 || property.items.maxLength !== 160 || property.minItems !== 1 || property.maxItems !== 8 || Object.keys(property.items).some(key => !['type','minLength','maxLength'].includes(key)))) throw Error('Invalid string array: ' + key);
      if (property.type !== 'array' && ['items','minItems','maxItems'].some(key => property[key] !== undefined)) throw Error('Invalid array constraints: ' + key);
      if ((key === 'revision' || key.endsWith('Revision')) && property.type !== 'string') throw Error('Capability revisions must be opaque strings: ' + capability.name + '.' + key);
      if (property.enum !== undefined && (property.type !== 'string' || !Array.isArray(property.enum) || !property.enum.length ||
        property.enum.some(value => typeof value !== 'string') || new Set(property.enum).size !== property.enum.length)) throw Error('Invalid capability enum: ' + capability.name + '.' + key);
      for (const bound of ['minLength', 'maxLength']) if (property[bound] !== undefined &&
        (property.type !== 'string' || !Number.isSafeInteger(property[bound]) || property[bound] < 0)) throw Error('Invalid string bound: ' + capability.name + '.' + key);
      for (const bound of ['minimum', 'maximum']) if (property[bound] !== undefined &&
        (property.type !== 'integer' || !Number.isSafeInteger(property[bound]))) throw Error('Invalid integer bound: ' + capability.name + '.' + key);
      if ((property.minLength !== undefined && property.maxLength !== undefined && property.minLength > property.maxLength) ||
        (property.minimum !== undefined && property.maximum !== undefined && property.minimum > property.maximum)) throw Error('Inverted capability bounds: ' + capability.name + '.' + key);
      if (property.pattern !== undefined) {
        if (property.type !== 'string' || typeof property.pattern !== 'string') throw Error('Invalid capability pattern: ' + capability.name + '.' + key);
        try { new RegExp(property.pattern); } catch { throw Error('Invalid capability pattern: ' + capability.name + '.' + key); }
      }
    }
  }
  return manifest;
}

/** Pi and the native App service consume the same canonical input definitions. */
export function toPiToolDefinitions(manifest) {
  return validateCapabilityManifest(manifest).capabilities.map(capability => ({
    name: capability.name, description: capability.description, group: capability.group, parameters: clone(capability.inputSchema)
  }));
}

/** Offline export only; a future MCP adapter must still supply execution/auth. */
export function toMcpToolDefinitions(manifest) {
  return validateCapabilityManifest(manifest).capabilities.map(capability => ({
    name: capability.name, description: capability.description, inputSchema: clone(capability.inputSchema),
    annotations: { readOnlyHint: capability.readOnly }
  }));
}
