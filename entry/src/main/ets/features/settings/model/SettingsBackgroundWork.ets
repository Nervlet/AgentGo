import { localized } from '../../../shared/i18n/Localization';

/**
 * Settings writes keep running after their page closes. A page that is still open shows the result inline;
 * once it has closed, the workbench shows the result as a toast instead.
 */
export function reportSettingsResult(message: string): void {
  if (message) AppStorage.setOrCreate('settingsBackgroundResult', JSON.stringify([Date.now(), message]));
}

export function settingsResultMessage(payload: string): string {
  try {
    const value = JSON.parse(payload) as Array<number | string>;
    return typeof value[1] === 'string' ? value[1] as string : '';
  } catch (_) { return ''; }
}

/** `title` names the page or feature, e.g. "Network Acceleration". */
export function settingsSaved(title: string): string {
  return localized($r('app.string.settings_background_saved'), title);
}

export function settingsNotSaved(title: string, reason: string): string {
  return localized($r('app.string.settings_background_not_saved'), title, reason);
}

/** Remote reads give up after this delay so a slow SSH connection never leaves a page waiting. */
export const SETTINGS_READ_TIMEOUT_MS: number = 30000;

/** Rejects when `operation` takes too long. The operation itself keeps running; callers drop its late result. */
export function withReadTimeout<T>(operation: Promise<T>, timeoutMs: number = SETTINGS_READ_TIMEOUT_MS): Promise<T> {
  let timer: number = -1;
  const timeout = new Promise<T>((_resolve, reject): void => {
    timer = setTimeout((): void => {
      reject(new Error(localized($r('app.string.settings_core_read_timed_out_check_the_ssh_connection_and_retry_184'))));
    }, timeoutMs);
  });
  return Promise.race<T>([operation, timeout]).finally((): void => { clearTimeout(timer); });
}
