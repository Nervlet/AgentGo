export interface WindowChrome {
  enabled: boolean;
  windowWidth: number;
  right: number;
  top: number;
  width: number;
  height: number;
}

export function emptyWindowChrome(): WindowChrome {
  return { enabled: false, windowWidth: 0, right: 0, top: 0, width: 0, height: 0 };
}

export function desktopWindowChrome(deviceType: string): boolean {
  return deviceType === '2in1' || deviceType === 'pc';
}

/** Reserve only the part of a header that intersects the native window controls, in window vp. */
export function windowHeaderInset(chrome: WindowChrome, x: number, y: number, width: number, height: number, gap: number): number {
  if (!chrome.enabled || ![x, y, width, height, chrome.windowWidth, chrome.right, chrome.top, chrome.width, chrome.height]
    .every((value: number): boolean => Number.isFinite(value)) || width <= 0 || height <= 0 || chrome.width <= 0 || chrome.height <= 0) return 0;
  const left = chrome.windowWidth - chrome.right - chrome.width;
  if (y >= chrome.top + chrome.height || y + height <= chrome.top || x + width <= left || x >= chrome.windowWidth - chrome.right) return 0;
  return Math.max(0, Math.min(width, x + width - left + gap));
}
