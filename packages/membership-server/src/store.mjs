import { DatabaseSync } from 'node:sqlite';
import { randomBytes, createHash } from 'node:crypto';

export const opaque = () => randomBytes(32).toString('base64url');
const hash = value => createHash('sha256').update(value).digest('hex');
export class MembershipError extends Error {
  constructor(code, message, status = 400) { super(message); this.code = code; this.status = status; }
}
export function requireValue(condition, code, message, status = 400) {
  if (!condition) throw new MembershipError(code, message, status);
}
export function addMonth(time) {
  const date = new Date(time), day = date.getUTCDate();
  date.setUTCDate(1); date.setUTCMonth(date.getUTCMonth() + 1);
  const last = new Date(Date.UTC(date.getUTCFullYear(), date.getUTCMonth() + 1, 0)).getUTCDate();
  date.setUTCDate(Math.min(day, last)); return date.getTime();
}

/** Only verified gateway data reaches this store. No caller-supplied expiry or account ID is trusted. */
export class MembershipStore {
  constructor(path = ':memory:', clock = Date.now) {
    this.clock = clock; this.db = new DatabaseSync(path);
    this.db.exec(`PRAGMA journal_mode=WAL; PRAGMA foreign_keys=ON; PRAGMA busy_timeout=5000;
      CREATE TABLE IF NOT EXISTS users(id TEXT PRIMARY KEY, subject TEXT UNIQUE NOT NULL, trial_start INTEGER);
      CREATE TABLE IF NOT EXISTS challenges(id TEXT PRIMARY KEY, nonce TEXT NOT NULL, expires INTEGER NOT NULL);
      CREATE TABLE IF NOT EXISTS sessions(token_hash TEXT PRIMARY KEY, user_id TEXT NOT NULL REFERENCES users(id), expires INTEGER NOT NULL);
      CREATE TABLE IF NOT EXISTS purchases(id TEXT PRIMARY KEY, user_id TEXT NOT NULL REFERENCES users(id), token TEXT NOT NULL,
        product_id TEXT NOT NULL, product_type INTEGER NOT NULL, purchase_time INTEGER NOT NULL,
        expires INTEGER NOT NULL, revoked INTEGER NOT NULL, auto_renew INTEGER NOT NULL, checked INTEGER NOT NULL, signed INTEGER NOT NULL,
        order_id TEXT NOT NULL, finish_pending INTEGER NOT NULL);
      CREATE INDEX IF NOT EXISTS purchases_user ON purchases(user_id);
      CREATE TABLE IF NOT EXISTS notifications(id TEXT PRIMARY KEY, received INTEGER NOT NULL);`);
  }
  close() { this.db.close(); }
  transaction(fn) {
    this.db.exec('BEGIN IMMEDIATE');
    try { const result = fn(); this.db.exec('COMMIT'); return result; }
    catch (error) { this.db.exec('ROLLBACK'); throw error; }
  }
  challenge() {
    const now = this.clock();
    this.db.prepare('DELETE FROM challenges WHERE expires <= ?').run(now);
    this.db.prepare('DELETE FROM sessions WHERE expires <= ?').run(now);
    const id = opaque(), nonce = opaque();
    this.db.prepare('INSERT INTO challenges VALUES(?,?,?)').run(id, nonce, now + 300_000);
    return { id, nonce };
  }
  takeChallenge(id) {
    return this.transaction(() => {
      const value = this.db.prepare('SELECT * FROM challenges WHERE id=?').get(id);
      this.db.prepare('DELETE FROM challenges WHERE id=?').run(id);
      requireValue(value && value.expires > this.clock(), 'LOGIN_EXPIRED', '登录已失效，请重试', 401);
      return value;
    });
  }
  login(subject) {
    return this.transaction(() => {
      this.db.prepare('INSERT OR IGNORE INTO users(id,subject) VALUES(?,?)').run(opaque(), subject);
      const user = this.db.prepare('SELECT id FROM users WHERE subject=?').get(subject);
      const token = opaque(), expiresAt = this.clock() + 30 * 86400_000;
      this.db.prepare('INSERT INTO sessions VALUES(?,?,?)').run(hash(token), user.id, expiresAt);
      return { token, expiresAt, userId: user.id };
    });
  }
  authenticate(token) {
    requireValue(typeof token === 'string' && token.length <= 256, 'UNAUTHORIZED', '请先登录华为账号', 401);
    const session = this.db.prepare('SELECT user_id,expires FROM sessions WHERE token_hash=?').get(hash(token));
    requireValue(session && session.expires > this.clock(), 'UNAUTHORIZED', '登录已过期，请重新登录', 401);
    return session.user_id;
  }
  logout(token) { this.db.prepare('DELETE FROM sessions WHERE token_hash=?').run(hash(token)); }
  hasUser(id) { return !!this.db.prepare('SELECT id FROM users WHERE id=?').get(id); }
  trial(userId) {
    this.db.prepare('UPDATE users SET trial_start=? WHERE id=? AND trial_start IS NULL').run(this.clock(), userId);
    return this.entitlement(userId);
  }
  purchases(userId) { return this.db.prepare('SELECT * FROM purchases WHERE user_id=?').all(userId); }
  purchaseById(id) { return this.db.prepare('SELECT * FROM purchases WHERE id=?').get(id); }
  purchaseByToken(token) { return this.db.prepare('SELECT * FROM purchases WHERE token=? ORDER BY checked DESC LIMIT 1').get(token); }
  save(userId, purchase) {
    return this.transaction(() => {
      requireValue(this.hasUser(userId), 'UNKNOWN_ACCOUNT', '订单所属账号不存在', 409);
      const previous = this.db.prepare('SELECT * FROM purchases WHERE id=?').get(purchase.id);
      requireValue(!previous || previous.user_id === userId, 'ORDER_OWNED', '此订单属于另一个 AgentGo 账号', 409);
      if (previous && previous.signed > purchase.signed) return;
      // A revoked one-time order must never be resurrected by an older delivery retry.
      const revoked = purchase.revoked || (purchase.type === 3 && previous?.revoked === 1);
      this.db.prepare(`INSERT INTO purchases VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?) ON CONFLICT(id) DO UPDATE SET
        token=excluded.token,product_id=excluded.product_id,purchase_time=excluded.purchase_time,
        expires=excluded.expires,revoked=excluded.revoked,auto_renew=excluded.auto_renew,
        checked=excluded.checked,signed=excluded.signed,order_id=excluded.order_id,finish_pending=excluded.finish_pending`).run(
        purchase.id, userId, purchase.token, purchase.productId, purchase.type, purchase.purchaseTime,
        purchase.expires, revoked ? 1 : 0, purchase.autoRenew ? 1 : 0, this.clock(), purchase.signed,
        purchase.orderId, purchase.needsFinish && !revoked ? 1 : 0);
    });
  }
  finished(id) { this.db.prepare('UPDATE purchases SET finish_pending=0 WHERE id=?').run(id); }
  seen(id) { return !!this.db.prepare('SELECT id FROM notifications WHERE id=?').get(id); }
  notified(id) { this.db.prepare('INSERT OR IGNORE INTO notifications VALUES(?,?)').run(id, this.clock()); }
  entitlement(userId) {
    const now = this.clock(), user = this.db.prepare('SELECT * FROM users WHERE id=?').get(userId);
    requireValue(user, 'UNAUTHORIZED', '请先登录华为账号', 401);
    const trialEnd = user.trial_start === null ? 0 : user.trial_start + 7 * 86400_000;
    let expiresAt = trialEnd, source = trialEnd > now ? 'trial' : 'none', productId = '', autoRenew = false;
    const purchases = this.purchases(userId).filter(p => !p.revoked);
    // Each paid calendar month is granted exactly once. Deterministic ordering makes restore/replay safe.
    let monthEnd = 0;
    for (const p of purchases.filter(p => p.product_type === 3).sort((a,b) => a.purchase_time - b.purchase_time || a.id.localeCompare(b.id))) {
      monthEnd = addMonth(Math.max(monthEnd, p.purchase_time));
      if (monthEnd > expiresAt) { expiresAt = monthEnd; source = 'paid'; productId = p.product_id; }
    }
    for (const p of purchases.filter(p => p.product_type === 2)) {
      if (p.expires > expiresAt) { expiresAt = p.expires; source = 'paid'; productId = p.product_id; autoRenew = !!p.auto_renew; }
    }
    return { userId, serverTime: now, expiresAt, active: expiresAt > now, source: expiresAt > now ? source : 'none',
      productId, autoRenew, trialAvailable: user.trial_start === null,
      // A bounded lease prevents cached membership from surviving refunds indefinitely.
      refreshAfter: now + 86400_000, validUntil: Math.min(expiresAt, now + 3 * 86400_000) };
  }
}
