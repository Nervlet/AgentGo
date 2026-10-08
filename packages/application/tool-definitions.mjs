// Pure metadata adapters. Execution and authorization belong to the App service;
// exporting an MCP-shaped description does not start or implement an MCP server.
export const CAPABILITY_HANDLERS = ['application', 'integrations', 'configuration', 'sessions', 'workspace', 'hosts', 'management', 'forks'];
const handlers = new Set(CAPABILITY_HANDLERS);
const secretProperties = new Set(['password', 'privateKey', 'passphrase', 'apiKey', 'token', 'clientId', 'clientSecret', 'secret', 'authorization', 'cookie']);
const scopes = new Set(['app', 'target', 'project', 'session']);
const propertyFields = new Set(['type', 'description', 'enum', 'minLength', 'maxLength', 'pattern', 'minimum', 'maximum', 'items', 'minItems', 'maxItems']);
const clone = value => JSON.parse(JSON.stringify(value));
const object = value => value !== null && typeof value === 'object' && !Array.isArray(value);
const nonempty = value => typeof value === 'string' && value.trim().length > 0;

export function validateCapabilityManifest(manifest) {
  if (!object(manifest) || manifest.schemaVersion !== 1 || !Array.isArray(manifest.capabilities) || !manifest.capabilities.length ||
    !Array.isArray(manifest.uiActions) || !manifest.uiActions.length ||
    Object.keys(manifest).some(key => !['schemaVersion', 'capabilities', 'uiActions'].includes(key))) throw Error('Invalid application capability manifest');
  const names = new Set();
  for (const capability of manifest.capabilities) {
    if (!object(capability) || !/^[a-z][a-z0-9_]{0,79}$/.test(capability.name ?? '') || names.has(capability.name) ||
      !['core','sessions','projects','models','plugins','instructions','settings','mcp','files','linux'].includes(capability.group) || !nonempty(capability.description) || !scopes.has(capability.scope) || typeof capability.readOnly !== 'boolean' || !handlers.has(capability.handler) ||
      Object.keys(capability).some(key => !['name', 'description', 'scope', 'readOnly', 'inputSchema', 'group', 'handler'].includes(key))) throw Error('Invalid or duplicate application capability');
    names.add(capability.name);
    const schema = capability.inputSchema;
    if (!object(schema) || schema.type !== 'object' || !object(schema.properties) || schema.additionalProperties !== false ||
      !Array.isArray(schema.required) || new Set(schema.required).size !== schema.required.length ||
      schema.required.some(key => typeof key !== 'string' || !Object.hasOwn(schema.properties, key)) ||
      Object.keys(schema).some(key => !['type', 'properties', 'required', 'additionalProperties'].includes(key))) throw Error('Invalid capability input schema: ' + capability.name);
    for (const [key, property] of Object.entries(schema.properties)) {
      if (secretProperties.has(key)) throw Error('Secret values are forbidden in application tool contracts: ' + capability.name + '.' + key);
      if (!/^[a-zA-Z][a-zA-Z0-9]*$/.test(key) || !object(property) || !['string', 'boolean', 'integer', 'array'].includes(property.type) ||
        Object.keys(property).some(field => !propertyFields.has(field)) ||
        (property.description !== undefined && !nonempty(property.description))) throw Error('Invalid flat capability property: ' + capability.name + '.' + key);
      if (property.type === 'array' && (property.items?.type !== 'string' || property.items.minLength !== 1 || property.items.maxLength !== 160 || !Number.isSafeInteger(property.minItems) || !Number.isSafeInteger(property.maxItems) || property.minItems < 0 || property.maxItems < 1 || property.maxItems > 100 || property.minItems > property.maxItems || Object.keys(property.items).some(key => !['type','minLength','maxLength'].includes(key)))) throw Error('Invalid string array: ' + key);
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
  const actionIds = new Set(), byName = new Map(manifest.capabilities.map(capability => [capability.name, capability]));
  for (const action of manifest.uiActions) {
    if (!object(action) || !/^[a-z][A-Za-z0-9_.-]{0,99}$/.test(action.id ?? '') || actionIds.has(action.id) ||
      !handlers.has(action.handler) || !['tool','interaction','presentation'].includes(action.exposure) || !Array.isArray(action.tools) ||
      new Set(action.tools).size !== action.tools.length || Object.keys(action).some(key => !['id','handler','exposure','tools','reason'].includes(key)) ||
      (action.exposure === 'tool' && !action.tools.length) || (action.exposure === 'presentation' && action.tools.length) ||
      (action.exposure !== 'tool' && !nonempty(action.reason)) || (action.reason !== undefined && !nonempty(action.reason)))
      throw Error('Invalid or duplicate UI action: ' + action?.id);
    actionIds.add(action.id);
    for (const name of action.tools) {
      const capability = byName.get(name);
      if (!capability) throw Error('UI action refers to an undeclared tool: ' + action.id + '.' + name);
      if (capability.handler !== action.handler) throw Error('UI action and tool handlers disagree: ' + action.id + '.' + name);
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

/** Metadata export only; shared application services supply execution and authorization. */
export function toMcpToolDefinitions(manifest) {
  return validateCapabilityManifest(manifest).capabilities.map(capability => ({
    name: capability.name, description: capability.description, inputSchema: clone(capability.inputSchema),
    annotations: { readOnlyHint: capability.readOnly }
  }));
}
