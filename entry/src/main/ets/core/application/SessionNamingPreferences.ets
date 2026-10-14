import { localized } from '../../shared/i18n/Localization';
import { common } from '@kit.AbilityKit';
import { readSettingsFile, writeSettingsFile } from '../storage/SettingsFile';
export interface SessionNamingConfig { enabled: boolean; revision: number; }
/** One App-level switch applies equally to phone and SSH sessions. */
export class SessionNamingPreferences {
  private static path: string = '';
  private static current: SessionNamingConfig = { enabled: true, revision: 0 };
  private static listeners: Set<() => void> = new Set<() => void>();
  static initialize(context: common.UIAbilityContext): void {
    SessionNamingPreferences.path = context.filesDir + '/session-naming-v1.json';
    SessionNamingPreferences.current = { enabled: true, revision: 0 };
    try {
      const value = readSettingsFile(SessionNamingPreferences.path, 4096);
      if (value === undefined) return;
      const config = JSON.parse(value) as SessionNamingConfig;
      if (typeof config.enabled !== 'boolean' || !Number.isSafeInteger(config.revision) || config.revision < 0) throw new Error(localized($r('app.string.application_invalid_configuration')));
      SessionNamingPreferences.current = { enabled: config.enabled, revision: config.revision };
    } catch (_) { // A damaged optional setting must not prevent the workbench from opening.
      SessionNamingPreferences.current = { enabled: false, revision: 0 };
    }
  }
  static view(): SessionNamingConfig { return { enabled: SessionNamingPreferences.current.enabled, revision: SessionNamingPreferences.current.revision }; }
  static subscribe(listener: () => void): () => void { SessionNamingPreferences.listeners.add(listener); return () => { SessionNamingPreferences.listeners.delete(listener); }; }
  static setEnabled(enabled: boolean, revision?: number): void {
    if (!SessionNamingPreferences.path || typeof enabled !== 'boolean') throw new Error(localized($r('app.string.application_automatic_naming_settings_are_not_ready')));
    if (revision !== undefined && revision !== SessionNamingPreferences.current.revision) throw new Error(localized($r('app.string.application_configuration_changed_read_it_again')));
    if (enabled === SessionNamingPreferences.current.enabled) return;
    const next: SessionNamingConfig = { enabled, revision: SessionNamingPreferences.current.revision + 1 };
    writeSettingsFile(SessionNamingPreferences.path, JSON.stringify(next));
    SessionNamingPreferences.current = next;
    SessionNamingPreferences.listeners.forEach((listener: () => void) => listener());
  }
}
