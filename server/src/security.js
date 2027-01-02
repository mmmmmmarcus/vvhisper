import { createPublicKey, verify, createHmac, randomBytes, timingSafeEqual } from 'node:crypto';


export class Denied extends Error { constructor(status = 401) { super('Request unavailable'); this.status = status; } }
export const secret = () => randomBytes(32).toString('base64url');
export const digest = (value, key) => createHmac('sha256', key).update(value).digest('hex');
export class SessionStore {
  constructor(db, key, now = () => Math.floor(Date.now() / 1000)) {
    if (Buffer.byteLength(key) < 32) throw new Error('A strong SESSION_SECRET is required');
    this.key = key; this.now = now; this.db = db;
    this.db.exec(`
      CREATE TABLE IF NOT EXISTS challenges (id TEXT PRIMARY KEY, peer TEXT, expires INTEGER);
      CREATE TABLE IF NOT EXISTS installations (id TEXT PRIMARY KEY, publicKey TEXT UNIQUE, revoked INTEGER DEFAULT 0);
      CREATE TABLE IF NOT EXISTS sessions (hash TEXT PRIMARY KEY, device TEXT, expires INTEGER);
      CREATE TABLE IF NOT EXISTS consumed (nonce TEXT PRIMARY KEY, expires INTEGER);
      CREATE TABLE IF NOT EXISTS invites (hash TEXT PRIMARY KEY, expires INTEGER);
      CREATE TABLE IF NOT EXISTS limits (bucket TEXT PRIMARY KEY, value INTEGER, expires INTEGER);`);
  }
  limit(bucket, amount, maximum, seconds = 86400) {
    const now = this.now(), window = Math.floor(now / seconds), id = `${bucket}:${window}`;
    const changed = this.db.prepare(`INSERT INTO limits SELECT ?,?,? WHERE ? <= ?
      ON CONFLICT(bucket) DO UPDATE SET value=value+excluded.value WHERE value+excluded.value <= ?`)
      .run(id, amount, (window + 1) * seconds, amount, maximum, maximum);
    if (!changed.changes) throw new Denied(429);
  }
  challenge(peer) {
    this.limit(`challenge:${peer}`, 1, 10, 60); this.limit('challenge:global', 1, 500, 60);
    const id = secret(); this.db.prepare('INSERT INTO challenges VALUES (?, ?, ?)').run(id, peer, this.now() + 120); return id;
  }
  consumeChallenge(id, peer) {
    const row = this.db.prepare('DELETE FROM challenges WHERE id=? RETURNING *').get(id);
    if (!row || row.peer !== peer || row.expires <= this.now()) throw new Denied();
  }
  invite() {
    const code = randomBytes(16).toString('hex');
    this.db.prepare('INSERT INTO invites VALUES (?,?)').run(digest(code, this.key), this.now() + 600);
    return code;
  }
  consumeInvite(code) {
    if (!this.db.prepare('DELETE FROM invites WHERE hash=? AND expires>?').run(digest(code, this.key), this.now()).changes) throw new Denied();
  }
  enroll(publicKey, signed = false) {
    const key = createPublicKey({ key: Buffer.from(publicKey, 'base64'), type: 'spki', format: 'der' });
    if (key.asymmetricKeyDetails?.namedCurve !== 'prime256v1' ||
        key.export({ type: 'spki', format: 'der' }).toString('base64') !== publicKey) throw new Denied();
    const id = digest(publicKey, this.key);
    this.db.prepare('INSERT INTO installations (id,publicKey) VALUES (?,?)').run(id, publicKey);
    return this.issue(id, signed);
  }
  issue(device, signed) {
    const token = secret(), expiresAt = this.now() + (signed ? 43200 : 86400);
    this.db.prepare('INSERT INTO sessions VALUES (?,?,?)').run(digest(signed ? "signed:" + token : token, this.key), device, expiresAt);
    return { token, expiresAt, signed };
  }
  renew(publicKey, challenge, signature, signed = false) {
    const row = this.db.prepare('SELECT id FROM installations WHERE publicKey=? AND revoked=0').get(publicKey);
    if (!row || !verify('sha256', Buffer.from((signed ? 'vvhisper-renew-v2:' : 'vvhisper-renew-v1:') + challenge),
      { key: Buffer.from(publicKey, 'base64'), type: 'spki', format: 'der' }, Buffer.from(signature, 'base64'))) throw new Denied();
    this.limit('renew:' + row.id, 1, 6, 3600);
    return this.issue(row.id, signed);
  }
  ticket(header, path, hash) {
    if (!/^Bearer [A-Za-z0-9_-]{43}$/.test(header ?? '')) throw new Denied();
    const row = this.db.prepare('SELECT device,expires FROM sessions JOIN installations ON device=id WHERE hash=? AND revoked=0 AND expires>?')
      .get(digest(header.slice(7), this.key), this.now());
    if (!row) throw new Denied();
    if (path === '/v1/polish' ? !/^[a-f0-9]{64}$/.test(hash) :
        !['/v1/asr/live', '/v1/asr/refined'].includes(path) || hash !== '') throw new Denied(400);
    this.limit('ticket:' + row.device, 1, 120, 60);
    const exp = Math.min(row.expires, this.now() + 60);
    const body = Buffer.from(JSON.stringify({ sub: row.device, exp, path, hash, nonce: secret() })).toString('base64url');
    return { ticket: body + '.' + digest(body, this.key) };
  }
  authorizeSigned(header, path, hash) {
    const parts = /^Bearer v2[.]([A-Za-z0-9_-]{43})[.]([0-9]{10})[.]([a-f0-9]{32})[.]([A-Za-z0-9+/]{90,100}={0,2})$/.exec(header);
    if (!parts) throw new Denied();
    const [, token, timestamp, nonce, signature] = parts;
    const now = this.now(), issued = Number(timestamp);
    if (issued > now + 30 || issued + 60 <= now) throw new Denied();
    const edit = path === '/v1/polish' || path === '/v1/direct-keys' || path === '/v1/quota';
    if (edit ? !/^[a-f0-9]{64}$/.test(hash) :
        !['/v1/asr/live', '/v1/asr/refined'].includes(path) || hash !== '') throw new Denied();
    // Separate lookup domain prevents a signed session ID from buying legacy bearer tickets.
    const row = this.db.prepare('SELECT device,publicKey,expires FROM sessions JOIN installations ON device=id WHERE hash=? AND revoked=0 AND expires>?')
      .get(digest('signed:' + token, this.key), now);
    if (!row) throw new Denied();
    const payload = ['vvhisper-request-v2', token, timestamp, nonce, edit ? 'POST' : 'GET', path, hash].join('\n');
    if (!verify('sha256', Buffer.from(payload), { key: Buffer.from(row.publicKey, 'base64'), type: 'spki', format: 'der' },
      Buffer.from(signature, 'base64'))) throw new Denied();
    this.limit('ticket:' + row.device, 1, 120, 60);
    return this.consume(row.device, row.device + ':' + nonce, Math.min(row.expires, issued + 60));
  }
  authorize(header, path, hash = '') {
    if (header?.startsWith('Bearer v2.')) return this.authorizeSigned(header, path, hash);
    const match = /^Bearer ([A-Za-z0-9_-]{1,2048})[.]([a-f0-9]{64})$/.exec(header ?? '');
    if (!match || !timingSafeEqual(Buffer.from(digest(match[1], this.key)), Buffer.from(match[2]))) throw new Denied();
    const claims = JSON.parse(Buffer.from(match[1], 'base64url'));
    if (claims.path !== path || claims.hash !== hash || !Number.isSafeInteger(claims.exp) || claims.exp <= this.now()) throw new Denied();
    return this.consume(claims.sub, claims.nonce, claims.exp);
  }
  consume(device, nonce, expires) {
    // A single SQLite statement checks revocation and spends the nonce before any upstream work.
    const spent = this.db.prepare('INSERT OR IGNORE INTO consumed SELECT ?,? FROM installations WHERE id=? AND revoked=0')
      .run(nonce, expires, device);
    if (!spent.changes) throw new Denied();
    return device;
  }
  revoke(id) { this.db.prepare('UPDATE installations SET revoked=1 WHERE id=?').run(id); }
  cleanup() {
    for (const table of ['sessions', 'consumed', 'invites']) this.db.prepare('DELETE FROM ' + table + ' WHERE expires<=?').run(this.now());
    this.db.prepare('DELETE FROM challenges WHERE expires<=?').run(this.now());
    this.db.prepare('DELETE FROM limits WHERE expires<=?').run(this.now());
  }
  close() { this.db.close(); }
}
