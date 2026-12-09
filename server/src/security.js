import { createHmac, randomBytes, timingSafeEqual } from 'node:crypto';
import { DatabaseSync } from 'node:sqlite';

export class Denied extends Error { constructor(status = 401) { super('Request unavailable'); this.status = status; } }
export const secret = () => randomBytes(32).toString('base64url');
export const digest = (value, key) => createHmac('sha256', key).update(value).digest('hex');
export class Store {
  constructor(path, key, now = () => Math.floor(Date.now() / 1000)) {
    if (Buffer.byteLength(key) < 32) throw new Error('A strong SESSION_SECRET is required');
    this.key = key; this.now = now; this.db = new DatabaseSync(path);
    this.db.exec(`PRAGMA journal_mode=WAL; PRAGMA busy_timeout=5000;
      CREATE TABLE IF NOT EXISTS challenges (id TEXT PRIMARY KEY, peer TEXT, expires INTEGER);
      CREATE TABLE IF NOT EXISTS devices (id TEXT PRIMARY KEY, refresh TEXT UNIQUE, expires INTEGER, revoked INTEGER DEFAULT 0);
      CREATE TABLE IF NOT EXISTS limits (bucket TEXT PRIMARY KEY, value INTEGER, expires INTEGER);`);
  }
  limit(bucket, amount, maximum, seconds = 86400) {
    const now = this.now(), window = Math.floor(now / seconds), id = `${bucket}:${window}`;
    this.db.exec('BEGIN IMMEDIATE');
    try {
      const count = this.db.prepare('SELECT value FROM limits WHERE bucket=?').get(id)?.value ?? 0;
      if (count + amount > maximum) throw new Denied(429);
      this.db.prepare('INSERT INTO limits VALUES (?, ?, ?) ON CONFLICT(bucket) DO UPDATE SET value=excluded.value').run(id, count + amount, (window + 1) * seconds);
      this.db.exec('COMMIT');
    } catch (error) { this.db.exec('ROLLBACK'); throw error; }
  }
  challenge(peer) {
    this.limit(`challenge:${peer}`, 1, 10, 60); this.limit('challenge:global', 1, 500, 60);
    const id = secret(); this.db.prepare('INSERT INTO challenges VALUES (?, ?, ?)').run(id, peer, this.now() + 120); return id;
  }
  consumeChallenge(id, peer) {
    const row = this.db.prepare('DELETE FROM challenges WHERE id=? RETURNING *').get(id);
    if (!row || row.peer !== peer || row.expires <= this.now()) throw new Denied();
  }
  enroll(id) {
    const refreshToken = secret();
    // Replaying a valid attestation cannot reset a device's quota or replace its refresh secret.
    this.db.prepare('INSERT INTO devices (id,refresh,expires) VALUES (?,?,?)').run(id, digest(refreshToken, this.key), this.now() + 30 * 86400);
    return { ...this.issue(id), refreshToken };
  }
  issue(id) {
    const expiresAt = this.now() + 600;
    const body = Buffer.from(JSON.stringify({ sub: id, exp: expiresAt, aud: 'vvhisper-speech', nonce: secret() })).toString('base64url');
    return { token: `${body}.${digest(body, this.key)}`, expiresAt };
  }
  refresh(refreshToken) {
    const row = this.db.prepare('SELECT * FROM devices WHERE refresh=?').get(digest(refreshToken, this.key));
    if (!row || row.revoked || row.expires <= this.now()) throw new Denied();
    this.limit(`refresh:${row.id}`, 1, 20, 60); return this.issue(row.id);
  }
  authorize(header) {
    if (typeof header !== 'string' || !header.startsWith('Bearer ') || header.length > 8192) throw new Denied();
    const parts = header.slice(7).split('.');
    if (parts.length !== 2 || !/^[a-f0-9]{64}$/.test(parts[1])) throw new Denied();
    const expected = Buffer.from(digest(parts[0], this.key), 'hex');
    if (!timingSafeEqual(expected, Buffer.from(parts[1], 'hex'))) throw new Denied();
    let claims; try { claims = JSON.parse(Buffer.from(parts[0], 'base64url')); } catch { throw new Denied(); }
    if (claims.aud !== 'vvhisper-speech' || !Number.isInteger(claims.exp) || claims.exp <= this.now() || claims.exp > this.now() + 600 || typeof claims.sub !== 'string') throw new Denied();
    const row = this.db.prepare('SELECT * FROM devices WHERE id=?').get(claims.sub);
    if (!row || row.revoked || row.expires <= this.now()) throw new Denied();
    return row.id;
  }
  revoke(id) { this.db.prepare('UPDATE devices SET revoked=1 WHERE id=?').run(id); }
  cleanup() {
    this.db.prepare('DELETE FROM challenges WHERE expires<=?').run(this.now());
    this.db.prepare('DELETE FROM limits WHERE expires<=?').run(this.now());
  }
  close() { this.db.close(); }
}
