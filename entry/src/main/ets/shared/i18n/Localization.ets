import { resourceManager } from '@kit.LocalizationKit';

let resources: resourceManager.ResourceManager | undefined;
let currentLocale: string = 'en';

/** Native resources remain the only translation catalog. Resolve at display time, never at module load. */
export function configureLocalization(manager: resourceManager.ResourceManager, locale: string): void {
  const configuration = manager.getConfigurationSync();
  configuration.locale = locale;
  resources = manager.getOverrideResourceManager(configuration);
  currentLocale = locale;
}

export function localizationLocale(): string { return currentLocale; }

export function localized(resource: Resource, ...args: Array<string | number>): string {
  if (!resources) throw new Error('Language resources are not initialized');
  return resources.getStringSync(resource.id, ...args);
}

export function localizedQuantity(resource: Resource, quantity: number, ...args: Array<string | number>): string {
  if (!resources) throw new Error('Language resources are not initialized');
  if (typeof resources.getIntPluralStringValueSync === 'function') {
    return resources.getIntPluralStringValueSync(resource.id, quantity, ...args);
  }
  // API 12–17 selects the plural form but has no variadic formatting overload.
  const template = resources.getPluralStringValueSync(resource.id, quantity);
  return template.replace(/%%|%(\d+)\$[dsf]/g, (token: string, index: string): string => {
    if (token === '%%') return '%';
    const argument = Number(index) - 1;
    if (argument < 0 || argument >= args.length) throw new Error('Missing plural resource argument');
    return String(args[argument]);
  });
}
