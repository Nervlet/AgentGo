import { localized } from '../../shared/i18n/Localization';
import { AppToolArgs } from '../agent/local/LocalAgentProtocol';
import { findCapabilityDefinition } from './CapabilityDefinitions';

/** Validate at the native boundary as well as in Pi; every future adapter shares this contract. */
export function validateCapabilityArgs(name: string, args: AppToolArgs): void {
  const definition = findCapabilityDefinition(name);
  if (!definition) throw new Error(localized($r('app.string.application_unsupported_app_tool')));
  if (!args || typeof args !== 'object' || Array.isArray(args)) throw new Error(localized($r('app.string.application_tool_arguments_must_be_an_object')));
  const values = args as Record<string, Object | undefined>;
  const schema = definition.inputSchema;
  schema.required.forEach((key: string) => {
    if (values[key] === undefined || values[key] === null) throw new Error(localized($r('app.string.application_missing_parameter'), key));
  });
  Object.keys(values).forEach((key: string) => {
    const property = schema.properties[key]; const value = values[key];
    if (!property) throw new Error(localized($r('app.string.application_unsupported_parameter'), key));
    if (value === undefined) return;
    if (property.type === 'string') {
      if (typeof value !== 'string' || (property.minLength !== undefined && value.length < property.minLength) ||
        (property.maxLength !== undefined && value.length > property.maxLength) ||
        (property.enum && !property.enum.includes(value)) || (property.pattern && !new RegExp(property.pattern).test(value)))
        throw new Error(localized($r('app.string.application_invalid_parameter'), key));
    } else if (property.type === 'array') {
      if (!Array.isArray(value) || value.length < (property.minItems ?? 0) || value.length > (property.maxItems ?? 8) ||
        !value.every((item: Object): boolean => typeof item === 'string' && item.length >= 1 && item.length <= 160) ||
        new Set(value as string[]).size !== value.length) throw new Error(localized($r('app.string.application_invalid_parameter'), key));
    } else if (property.type === 'boolean') {
      if (typeof value !== 'boolean') throw new Error(localized($r('app.string.application_invalid_parameter'), key));
    } else if (property.type === 'number' || property.type === 'integer') {
      if (typeof value !== 'number' || !Number.isFinite(value) || (property.type === 'integer' && !Number.isInteger(value)) ||
        (property.minimum !== undefined && value < property.minimum) || (property.maximum !== undefined && value > property.maximum))
        throw new Error(localized($r('app.string.application_invalid_parameter'), key));
    } else throw new Error(localized($r('app.string.application_unsupported_parameter_type'), key));
  });
}
