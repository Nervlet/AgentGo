import { SqliteStorage } from '@earendil-works/pi-durable/storage/sqlite';

function encode(value) {
  if (typeof value === 'bigint') return value.toString();
  if (value instanceof Uint8Array) {
    let text = ''; for (const byte of value) text += String.fromCharCode(byte);
    return { blob: btoa(text) };
  }
  if (value === null || typeof value === 'string' || (typeof value === 'number' && Number.isFinite(value))) return value;
  throw Error('Unsupported SQLite binding');
}
function decode(row) {
  if (!row) return undefined;
  return Object.fromEntries(Object.entries(row).map(([key, value]) => [key,
    value && typeof value === 'object' && typeof value.blob === 'string' ? Uint8Array.from(atob(value.blob), ch => ch.charCodeAt(0)) : value]));
}

/** A single owner serializes ordinary calls around transaction callbacks across the native bridge. */
export class NativeSqliteDatabase {
  #request; #tail = Promise.resolve(); #closed = false; #next = 0; #failure;
  constructor(request) { this.#request = request; }
  #enqueue(operation) {
    const next = this.#tail.then(() => {
      if (this.#closed) throw Error('SQLite connection is closed');
      if (this.#failure) throw this.#failure;
      return operation();
    });
    this.#tail = next.catch(() => {}); return next;
  }
  async #call(action, sql, params = [], transactionId) {
    const value = await this.#request('storage', { action, sql, bindings: params.map(encode), transactionId });
    return value ? JSON.parse(value) : undefined;
  }
  #executor(transactionId, valid = () => true) {
    const call = async (action, sql, params) => {
      if (!valid()) throw Error('SQLite transaction handle is no longer active');
      return this.#call(action, sql, params, transactionId);
    };
    return {
      exec: sql => call('exec', sql, []),
      run: (sql, ...params) => call('run', sql, params),
      get: async (sql, ...params) => decode(await call('get', sql, params)),
      all: async (sql, ...params) => (await call('all', sql, params)).map(decode)
    };
  }
  exec(sql) { return this.#enqueue(() => this.#executor().exec(sql)); }
  run(sql, ...params) { return this.#enqueue(() => this.#executor().run(sql, ...params)); }
  get(sql, ...params) { return this.#enqueue(() => this.#executor().get(sql, ...params)); }
  all(sql, ...params) { return this.#enqueue(() => this.#executor().all(sql, ...params)); }
  transaction(callback) {
    return this.#enqueue(async () => {
      const id = 'tx-' + ++this.#next;
      await this.#call('begin', undefined, [], id);
      let active = true;
      try {
        const value = await callback(this.#executor(id, () => active));
        active = false;
        await this.#call('commit', undefined, [], id);
        return value;
      } catch (error) {
        active = false;
        try { await this.#call('rollback', undefined, [], id); }
        catch (rollback) {
          this.#failure = new AggregateError([error, rollback], 'SQLite transaction outcome is unknown; reopen storage');
          throw this.#failure;
        }
        throw error;
      }
    });
  }
  async close() {
    // Closing must still release a connection whose transaction outcome is unknown.
    const closing = this.#tail.then(async () => {
      if (this.#closed) return;
      this.#closed = true;
      await this.#call('close');
    });
    this.#tail = closing.catch(() => {}); return closing;
  }
}

export async function openNativeDurableStorage(request) {
  await request('storage', { action: 'open' });
  const database = new NativeSqliteDatabase(request);
  try { return await SqliteStorage.open(database); }
  catch (error) { await database.close().catch(() => {}); throw error; }
}
