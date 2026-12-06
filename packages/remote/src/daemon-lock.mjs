import fs from 'node:fs';
import path from 'node:path';
import { randomUUID } from 'node:crypto';
import { DatabaseSync } from 'node:sqlite';

/** HiShell denies hard links. Hold a transaction on a separate owner-only database so process exit releases the lock. */
function acquireSqliteLock(data) {
  const file = path.join(data, 'daemon-lock.sqlite3');
  const current = fs.lstatSync(file, { throwIfNoEntry: false });
  if (current && (!current.isFile() || current.nlink !== 1 || current.uid !== process.getuid()))
    throw Error('Invalid daemon lock file');
  const db = new DatabaseSync(file);
  try {
    fs.chmodSync(file, 0o600);
    db.exec('PRAGMA busy_timeout=0; BEGIN IMMEDIATE');
  }
  catch (error) {
    db.close();
    if ((error.errcode & 255) === 5) return undefined; // SQLITE_BUSY
    throw error;
  }
  return () => db.close();
}

function acquireLinkLock(paths) {
  // Publish complete owner metadata atomically. An interrupted write cannot leave an empty main lock.
  const owner={pid:process.pid,nonce:randomUUID()};const claim=paths.lock+'.claim-'+owner.nonce;
  fs.writeFileSync(claim,JSON.stringify(owner),{flag:'wx',mode:0o600});
  try {
    try {fs.linkSync(claim,paths.lock);return true;}catch(error){if(error.code!=='EEXIST')throw error;}
    // Serialize stale-lock reclamation. Never let two starters unlink a new daemon's lock.
    const reaper=paths.lock+'.reaper';
    try {fs.linkSync(claim,reaper);}catch(error){if(error.code==='EEXIST')return false;throw error;}
    try {
      let previous;try{previous=JSON.parse(fs.readFileSync(paths.lock,'utf8'));}catch(error){if(error.code==='ENOENT'){try{fs.linkSync(claim,paths.lock);return true;}catch{return false;}}return false;}
      if(!Number.isInteger(previous.pid)||previous.pid<=0)return false;
      try{process.kill(previous.pid,0);return false;}catch(error){if(error.code!=='ESRCH')return false;}
      fs.unlinkSync(paths.lock);
      try{fs.linkSync(claim,paths.lock);return true;}catch(error){if(error.code==='EEXIST')return false;throw error;}
    }finally{fs.unlinkSync(reaper);}
  }finally{fs.unlinkSync(claim);}
}

export function acquireDaemonLock(paths, platform = process.platform) {
  if (platform === 'openharmony') return acquireSqliteLock(paths.data);
  if (!acquireLinkLock(paths)) return undefined;
  return () => {
    try {
      const owner = JSON.parse(fs.readFileSync(paths.lock, 'utf8'));
      if (owner.pid === process.pid) fs.unlinkSync(paths.lock);
    } catch { /* Already removed. */ }
  };
}
