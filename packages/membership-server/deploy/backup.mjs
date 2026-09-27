import { DatabaseSync, backup } from 'node:sqlite';
import { mkdir, readdir, stat, unlink } from 'node:fs/promises';
const directory = '/var/lib/agentgo-membership/backups';
process.umask(0o077);
await mkdir(directory, { recursive: true, mode: 0o700 });
const db = new DatabaseSync('/var/lib/agentgo-membership/membership.sqlite', { readOnly: true });
try { await backup(db, `${directory}/${new Date().toISOString().replaceAll(':', '-')}.sqlite`); }
finally { db.close(); }
for (const name of await readdir(directory)) {
  if (!/^\d{4}-\d{2}-\d{2}T[\dTZ.\-]+\.sqlite$/.test(name)) continue;
  const path = `${directory}/${name}`;
  if ((await stat(path)).mtimeMs < Date.now() - 7 * 86400000) await unlink(path);
}
console.info('Membership database backup complete');
