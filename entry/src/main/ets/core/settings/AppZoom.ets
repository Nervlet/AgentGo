import { localized } from '../../shared/i18n/Localization';
export const MIN_APP_ZOOM: number = 80;
export const MAX_APP_ZOOM: number = 140;
export const APP_ZOOM_STEP: number = 5;

export function validAppZoom(percent: number): boolean {
  return Number.isInteger(percent) && percent >= MIN_APP_ZOOM && percent <= MAX_APP_ZOOM && percent % APP_ZOOM_STEP === 0;
}

export function scaledAppZoom(start: number, scale: number): number {
  const base = validAppZoom(start) ? start : 100;
  if (!Number.isFinite(scale) || scale <= 0) return base;
  return Math.max(MIN_APP_ZOOM, Math.min(MAX_APP_ZOOM, Math.round(base * scale / APP_ZOOM_STEP) * APP_ZOOM_STEP));
}

export function appZoomDensity(systemDensity: number, percent: number): number {
  const density = systemDensity * percent / 100;
  if (!validAppZoom(percent) || !Number.isFinite(systemDensity) || systemDensity <= 0 || density < 0.5 || density > 4) {
    throw new Error(localized($r('app.string.settings_core_the_current_system_display_size_does_not_support_this_scale__2')));
  }
  return density;
}
