const AVATAR_COLORS: string[] = ['#D8915A', '#6F9F8D', '#7D79D8', '#5D9FC0', '#C47786', '#B59A55'];

/** Stable but varied identity for a conversation; no persisted UI state. */
export function sessionAvatarColor(key: string): string {
  let hash = 0;
  for (let index = 0; index < key.length; index++) hash = (hash * 31 + key.charCodeAt(index)) >>> 0;
  return AVATAR_COLORS[hash % AVATAR_COLORS.length] ?? '#D8915A';
}

export function sessionAvatarLabel(title: string): string {
  const value = title.trim();
  return value ? value.charAt(0).toUpperCase() : '#';
}
