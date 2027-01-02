import { Denied, digest } from './security.js';

const week = 604800;
// Monday 00:00 Asia/Shanghai, independent of device clock and time zone.
const start = now => Math.floor((now + 3 * 86400 + 28800) / week) * week - 3 * 86400 - 28800;

export class WeeklyQuota {
  constructor(store) {
    this.store = store;
    this.db = store.db;
    this.db.exec(`
      CREATE TABLE IF NOT EXISTS quota_accounts(device TEXT PRIMARY KEY, account TEXT, proUntil INTEGER);
      CREATE TABLE IF NOT EXISTS quota_holds(id TEXT PRIMARY KEY, device TEXT, account TEXT, period INTEGER,
        opened INTEGER, units INTEGER, paid INTEGER);
      CREATE INDEX IF NOT EXISTS quota_usage ON quota_holds(account,period);
      CREATE TABLE IF NOT EXISTS quota_totals(account TEXT PRIMARY KEY, period INTEGER, units INTEGER);`);
    this.cleanup();
    // Migrate completed holds without counting retries or storing speech history.
    if (this.db.prepare('SELECT 1 FROM quota_holds WHERE units IS NOT NULL LIMIT 1').get()) {
      this.atomic(() => {
        for (const row of this.db.prepare('SELECT account,period,SUM(units) AS total FROM quota_holds WHERE paid=0 AND units IS NOT NULL GROUP BY account,period').all())
          this.credit(row.account, row.period, row.total);
        this.db.prepare('DELETE FROM quota_holds WHERE units IS NOT NULL').run();
      });
    }
  }
  atomic(fn) {
    if (this.db.transactionSync) return this.db.transactionSync(fn);
    this.db.exec('BEGIN IMMEDIATE');
    try { fn(); this.db.exec('COMMIT'); }
    catch (error) { this.db.exec('ROLLBACK'); throw error; }
  }
  credit(account, period, units) {
    if (!units || period !== start(this.store.now())) return;
    this.db.prepare(`INSERT INTO quota_totals VALUES(?,?,?)
      ON CONFLICT(account) DO UPDATE SET period=excluded.period,
      units=CASE WHEN period=excluded.period THEN MIN(500,units+excluded.units) ELSE excluded.units END`)
      .run(account, period, Math.min(500, units));
  }
  cleanup() {
    const now = this.store.now(), period = start(now);
    this.db.prepare('DELETE FROM quota_totals WHERE period<?').run(period);
    this.db.prepare('DELETE FROM quota_holds WHERE period<? OR (paid=1 AND opened<=?)').run(period, now - 160);
  }
  account(device) {
    return this.db.prepare('SELECT * FROM quota_accounts WHERE device=?').get(device);
  }
  requireBinding(device) {
    this.db.prepare('INSERT INTO quota_accounts VALUES(?,NULL,0)').run(device);
  }
  bind(device, identity) {
    const account = digest('apple:' + identity.account, this.store.key);
    if (!this.db.prepare(`INSERT INTO quota_accounts VALUES(?,?,?)
      ON CONFLICT(device) DO UPDATE SET account=excluded.account, proUntil=excluded.proUntil WHERE account IS NULL OR account=excluded.account`)
      .run(device, account, identity.proUntil).changes) throw new Denied(403);
    return this.status(device);
  }
  status(device) {
    const row = this.account(device);
    if (!row?.account) throw new Denied(403);
    const now = this.store.now(), period = start(now);
    const total = this.db.prepare('SELECT units FROM quota_totals WHERE account=? AND period=?')
      .get(row.account, period);
    return { used: total?.units ?? 0, reset: period + week, pro: row.proUntil > now };
  }
  check(device) {
    if (!this.account(device)) return; // Existing beta and paired Android installations.
    const state = this.status(device);
    if (!state.pro && state.used >= 500) throw new Denied(429);
  }
  // Synchronous in one Durable Object. Retrying the same commit is harmless.
  apply(device, { action, id, units }) {
    const row = this.account(device);
    if (!row?.account) throw new Denied(403);
    if (action === 'status') return this.status(device);
    if (typeof id !== 'string' || !/^[a-f0-9]{32}$/.test(id)) throw new Denied(400);
    const now = this.store.now(), hold = this.db.prepare('SELECT * FROM quota_holds WHERE id=?').get(id);
    if (hold && hold.device !== device) throw new Denied(403);
    if (action === 'finish') {
      if (!Number.isSafeInteger(units) || units < 0 || units > 500) throw new Denied(400);
      if (hold) this.atomic(() => {
        if (!hold.paid) this.credit(row.account, hold.period, units);
        // Reject a delayed duplicate begin without keeping an account or word count with its ID.
        this.db.prepare('INSERT OR IGNORE INTO consumed VALUES(?,?)')
          .run(digest('finished:' + id, this.store.key), now + 160);
        this.db.prepare('DELETE FROM quota_holds WHERE id=?').run(id);
      });
    } else if (action === 'begin') {
      const state = this.status(device);
      if (!state.pro && state.used >= 500) return { ...state, allowed: false };
      if (hold) {
        if (hold.units !== null || hold.opened + 160 <= now) throw new Denied(409);
      } else {
        if (this.db.prepare('SELECT 1 FROM consumed WHERE nonce=? AND expires>?')
          .get(digest('finished:' + id, this.store.key), now)) throw new Denied(409);
        this.store.limit('holds:' + row.account, 1, 24, 60);
        if (!state.pro) {
          if (this.db.prepare('SELECT id FROM quota_holds WHERE account=? AND units IS NULL AND opened>? AND paid=0')
            .get(row.account, now - 160)) throw new Denied(409);
          this.store.limit('free:' + row.account, 1, 150, 3600);
        }
        this.db.prepare('INSERT INTO quota_holds VALUES(?,?,?,?,?,NULL,?)')
          .run(id, device, row.account, start(now), now, Number(state.pro));
      }
      return { ...state, allowed: true };
    } else throw new Denied(400);
    return this.status(device);
  }
}
