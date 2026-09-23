import { AppToolArgs } from '../agent/local/LocalAgentProtocol';
import { findCapabilityDefinition } from './CapabilityDefinitions';

/** Validate at the native boundary as well as in Pi; every future adapter shares this contract. */
export function validateCapabilityArgs(name: string, args: AppToolArgs): void {
  const definition = findCapabilityDefinition(name);
  if (!definition) throw new Error('不支持的 App 工具');
  if (!args || typeof args !== 'object' || Array.isArray(args)) throw new Error('工具参数必须是对象');
  const values = args as Record<string, Object | undefined>;
  const schema = definition.inputSchema;
  schema.required.forEach((key: string) => {
    if (values[key] === undefined || values[key] === null) throw new Error('缺少参数：' + key);
  });
  Object.keys(values).forEach((key: string) => {
    const property = schema.properties[key]; const value = values[key];
    if (!property) throw new Error('不支持的参数：' + key);
    if (value === undefined) return;
    if (property.type === 'string') {
      if (typeof value !== 'string' || (property.minLength !== undefined && value.length < property.minLength) ||
        (property.maxLength !== undefined && value.length > property.maxLength) ||
        (property.enum && !property.enum.includes(value)) || (property.pattern && !new RegExp(property.pattern).test(value)))
        throw new Error('参数无效：' + key);
    } else if (property.type === 'array') {
      if (!Array.isArray(value) || value.length < (property.minItems ?? 0) || value.length > (property.maxItems ?? 8) ||
        !value.every((item: Object): boolean => typeof item === 'string' && item.length >= 1 && item.length <= 160) ||
        new Set(value as string[]).size !== value.length) throw new Error('参数无效：' + key);
    } else if (property.type === 'boolean') {
      if (typeof value !== 'boolean') throw new Error('参数无效：' + key);
    } else if (property.type === 'number' || property.type === 'integer') {
      if (typeof value !== 'number' || !Number.isFinite(value) || (property.type === 'integer' && !Number.isInteger(value)) ||
        (property.minimum !== undefined && value < property.minimum) || (property.maximum !== undefined && value > property.maximum))
        throw new Error('参数无效：' + key);
    } else throw new Error('不支持的参数类型：' + key);
  });
}
