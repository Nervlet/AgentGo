/**
 * Remote events and pi history carry UTC ISO timestamps. Conversations show the device clock,
 * so every caller must convert instead of slicing the UTC hour/minute out of the string.
 */
export function localClockTime(timestamp: string): string {
  const parsed = Date.parse(timestamp);
  if (!Number.isFinite(parsed)) return '';
  const date = new Date(parsed);
  return date.getHours().toString().padStart(2, '0') + ':' + date.getMinutes().toString().padStart(2, '0');
}
