import fs from 'node:fs';
import path from 'node:path';
import { DatabaseSync } from 'node:sqlite';

export const controlFile = root => path.join(root, 'control.sqlite3');

export function readControl(root) {
  const file = controlFile(root);
  const db = new DatabaseSync(file, {readOnly:true});
  try {
    return {
      sessions: db.prepare('SELECT session_id,snapshot,sequence_ceiling,pending_message FROM sessions ORDER BY session_id').all(),
      requests: db.prepare('SELECT session_id,request_id,run_id,hash,kind FROM requests ORDER BY session_id,request_id').all(),
      runs: db.prepare('SELECT run_id,session_id,status,updated_at,error FROM runs ORDER BY run_id').all()
    };
  } finally { db.close(); }
}

export function controlText(root) { return JSON.stringify(readControl(root)); }

export function assertNoLegacyState(root) {
  const sessions = path.join(root, 'sessions');
  if (!fs.existsSync(sessions)) return;
  for (const item of fs.readdirSync(sessions, {withFileTypes:true})) {
    if (item.isDirectory()) {
      const file = path.join(sessions, item.name, 'state.json');
      if (fs.existsSync(file)) throw new Error('legacy state.json still exists: ' + file);
    }
  }
}
