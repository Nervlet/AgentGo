export const SESSION_AVATAR_TONES: number = 6;

/** Stable but varied identity for a conversation; no persisted UI state. */
export function sessionAvatarTone(key: string): number {
  let hash = 0;
  for (let index = 0; index < key.length; index++) hash = (hash * 31 + key.charCodeAt(index)) >>> 0;
  return hash % SESSION_AVATAR_TONES;
}

export function sessionAvatarLabel(title: string): string {
  const value = title.trim();
  return value ? value.charAt(0).toUpperCase() : '#';
}
