import { createHash, createHmac, randomBytes } from 'node:crypto';
import { Denied } from './security.js';

const halfDay = 43200;
const model = 'doubao-seed-2-0-mini-260428';
const hash = data => createHash('sha256').update(data).digest('hex');

// Fixed OpenAPI operations only. No client-controlled URL, project or model.
export function volcAPI(env, send = fetch) {
  const { VOLC_ACCESS_KEY_ID: access, VOLC_SECRET_ACCESS_KEY: secret } = env;
  return async (action, input) => {
    if (!access || !secret) throw new Denied(503);
    const ark = action === 'GetApiKey';
    const service = ark ? 'ark' : 'speech_saas_prod';
    const host = 'open.volcengineapi.com';
    const query = 'Action=' + action + '&Version=' + (ark ? '2024-01-01' : action === 'UsageMonitoring' ? '2025-05-21' : '2025-05-20');
    const body = JSON.stringify(input), sha = hash(body);
    const date = new Date().toISOString().replace(/[:-]|[.]\d{3}/g, '');
    const scope = [date.slice(0, 8), 'cn-beijing', service, 'request'];
    const fields = 'host;x-content-sha256;x-date';
    const headers = ['host:' + host, 'x-content-sha256:' + sha, 'x-date:' + date, ''].join('\n');
    const canonical = ['POST', '/', query, headers, fields, sha].join('\n');
    const message = ['HMAC-SHA256', date, scope.join('/'), hash(canonical)].join('\n');
    const signingKey = scope.reduce((key, part) => createHmac('sha256', key).update(part).digest(), secret);
    const signature = createHmac('sha256', signingKey).update(message).digest('hex');
    let response;
    try { response = await send('https://' + host + '/?' + query, {
      method: 'POST', body, redirect: 'manual', signal: AbortSignal.timeout(4000),
      headers: { 'Content-Type': 'application/json', 'X-Date': date, 'X-Content-Sha256': sha,
        Authorization: 'HMAC-SHA256 Credential=' + access + '/' + scope.join('/') +
          ', SignedHeaders=' + fields + ', Signature=' + signature }
    }); } catch (error) {
      throw new IssuerFailure(action, error.name === 'TimeoutError' ? 'timeout' : 'transport');
    }
    const result = await response.json().catch(() => ({}));
    if (!response.ok || result.ResponseMetadata?.Error || !result.Result)
      throw new IssuerFailure(action, 'http_' + response.status);
    return result.Result;
  };
}

export class IssuerFailure extends Denied {
  constructor(action, reason) {
    super(503);
    this.stage = action + ':' + reason;
  }
}

// UTC midnight/noon are 08:00 and 20:00 in Beijing, independent of client clocks.
const overlap = 300, emergency = 1800;
const boundary = now => now - now % halfDay;
export const shardFor = device => createHash('sha256').update(device).digest()[0] % 4;

export class DirectLeases {
  constructor(store, project, api, rotations = '0,0,0,0', budget = null) {
    this.budget = budget;
    this.store = store;
    this.project = project;
    this.api = api;
    this.rotations = rotations.split(',');
    if (this.rotations.length !== 4 || this.rotations.some(v => !/^[0-9]{1,10}$/.test(v))) throw new Denied(503);
    this.pending = new Map();
    // The issuer can return identical values for simultaneous identical requests.
    // Store only a fingerprint and the pseudonymous owner until provider expiry.
    store.db.exec('CREATE TABLE IF NOT EXISTS ark_owners(fingerprint TEXT PRIMARY KEY, device TEXT, expires INTEGER)');
    this.issuanceSecond = 0;
    this.sequence = 0;
    this.cache = new Map();
    store.db.exec('CREATE TABLE IF NOT EXISTS direct_keys(name TEXT PRIMARY KEY, device TEXT, project TEXT, expires INTEGER, providerID INTEGER)');
  }
  async lookup(row) {
    const result = await this.api('ListAPIKeys', { ProjectName: row.project, OnlyAvailable: false });
    const matches = result.APIKeys.filter(item => item.Name === row.name);
    if (matches.length > 1 || (matches.length && row.providerID != null && matches[0].ID !== row.providerID))
      throw new Denied(503);
    if (!matches.length && (result.NextToken || result.TotalCount > result.APIKeys.length)) throw new Denied(503);
    return matches[0];
  }
  id(slot, shard) { return 'pool:' + shard + ':' + this.rotations[shard] + ':' + slot; }
  row(slot, shard) {
    return this.store.db.prepare('SELECT * FROM direct_keys WHERE device=? AND project=? AND providerID IS NOT NULL AND expires>?')
      .get(this.id(slot, shard), this.project, this.store.now());
  }
  async seed(slot, shard) {
    const id = this.id(slot, shard);
    if (this.pending.has(id)) return this.pending.get(id);
    const work = this.load(slot, shard);
    this.pending.set(id, work);
    try { return await work; } finally { this.pending.delete(id); }
  }
  async load(slot, shard) {
    const { db, now } = this.store;
    let row = this.row(slot, shard);
    if (!row) {
      if (db.prepare('SELECT COUNT(*) AS n FROM direct_keys').get().n >= 8 ||
          db.prepare('SELECT name FROM direct_keys WHERE expires<=?').get(now() - 120)) throw new Denied(503);
      // Reserve before awaiting the provider. A lost response leaves a short-lived
      // cleanup target. Neither speech nor Ark secrets are written to SQLite.
      this.store.limit('pool-create:' + shard, 1, 8, 3600);
      row = { name: 'vv' + randomBytes(12).toString('hex'), project: this.project,
        expires: slot + halfDay + overlap };
      db.prepare('INSERT INTO direct_keys VALUES (?,?,?,?,NULL)').run(row.name, this.id(slot, shard), row.project, now() + 120);
      await this.api('CreateAPIKey', { Name: row.name, ProjectName: row.project });
    }
    const cached = this.cache.get(row.name);
    if (cached && cached.until > now()) return { row, key: cached.key };
    const key = await this.lookup(row);
    if (!key?.APIKey || key.Disable || !Number.isSafeInteger(key.ID)) throw new IssuerFailure('lookup', 'unavailable');
    if (row.providerID == null) {
      if (!db.prepare('UPDATE direct_keys SET expires=?,providerID=? WHERE name=? AND expires>?')
          .run(row.expires, key.ID, row.name, now()).changes) throw new Denied(503);
      // A manually rotated shard stops issuing the previous key immediately.
      db.prepare('UPDATE direct_keys SET expires=MIN(expires,?) WHERE project=? AND device LIKE ? AND name<>?')
        .run(now() + overlap, row.project, 'pool:' + shard + ':%:' + slot, row.name);
    }
    this.cache.set(row.name, { key: key.APIKey, until: now() + 60 });
    return { row, key: key.APIKey };
  }
  async current(slot, shard) {
    try { return await this.seed(slot, shard); }
    catch (error) {
      // Only extend a still-live prior generation of the same shard, never a
      // manually retired one. Its original deadline is the hard reference.
      const { now, db } = this.store;
      const old = this.row(slot - halfDay, shard);
      if (!old || now() >= slot + emergency - 150) throw error;
      db.prepare('UPDATE direct_keys SET expires=? WHERE name=?').run(slot + emergency, old.name);
      return this.seed(slot - halfDay, shard);
    }
  }
  async issue(device, input = {}) {
    const { now } = this.store;
    const legacy = Object.keys(input).length === 0;
    if (!legacy && (Object.keys(input).length !== 1 || !Number.isSafeInteger(input.slot) ||
        input.slot % 900 !== 0 || input.slot > now() + 30 || input.slot < now() - 13 * 3600)) throw new Denied(400);
    if (!this.project) throw new Denied(503);
    if (this.budget?.blocked) throw new Denied(429); // Clients show their quota message.
    this.store.limit('leases:' + device, 1, 6, 60);
    const slot = boundary(now());
    const { row, key } = await this.current(slot, shardFor(device));
    const expiry = Math.min(row.expires, now() + (legacy ? 900 : halfDay));
    const { db } = this.store;
    for (let attempt = 0; attempt < 3; attempt++) {
      const second = now();
      if (second !== this.issuanceSecond) { this.issuanceSecond = second; this.sequence = 0; }
      const headroom = expiry - second - 160;
      if (headroom <= 0) break;
      // Stagger bulk refreshes by seconds. Retries draw a different duration
      // even across Worker restarts. Never exceed the advertised window.
      const jitter = attempt ? randomBytes(2).readUInt16BE() : this.sequence++;
      const duration = expiry - second - jitter % Math.min(attempt ? 120 : 60, headroom);
      const ark = await this.api('GetApiKey', { DurationSeconds: duration, ResourceType: 'presetendpoint',
        ResourceIds: [model], ProjectName: this.project });
      const arkExpiry = typeof ark.ExpiredTime === 'string'
        ? Math.floor(Date.parse(ark.ExpiredTime) / 1000) : ark.ExpiredTime;
      const expiresAt = Math.min(expiry, arkExpiry);
      if (!ark.ApiKey || !Number.isSafeInteger(arkExpiry) || expiresAt <= now() + 150)
        throw new IssuerFailure('ark', 'expiry');
      const claimed = db.prepare(`INSERT INTO ark_owners VALUES (?,?,?)
        ON CONFLICT(fingerprint) DO UPDATE SET expires=MAX(expires,excluded.expires)
        WHERE device=excluded.device`).run(hash(ark.ApiKey), device, arkExpiry);
      if (claimed.changes) return { seedKey: key, arkKey: ark.ApiKey, expiresAt };
    }
    throw new IssuerFailure('ark', 'duplicate');
  }
  async maintain() {
    let unchecked = false;
    if (this.project && this.budget) {
      try { await this.budget.check(); this.budget.failure = null; } catch (error) { unchecked = true; this.budget.failure = error.stage ?? 'invalid_report'; }
      // Retire every live key now. Deleting them at the provider also stops
      // clients that still hold a lease, or a copied key.
      if (this.budget.blocked) {
        this.store.db.prepare('UPDATE direct_keys SET expires=? WHERE project=? AND expires>?')
          .run(this.store.now(), this.project, this.store.now());
        this.cache.clear();
      }
    }
    await this.sweep();
    if (!this.project) return;
    if (this.budget?.blocked) return;
    const { now } = this.store;
    const slot = boundary(now());
    let failed = false;
    for (let shard = 0; shard < 4; shard++) {
      try {
        if (!this.row(slot, shard)) await this.current(slot, shard);
        const next = slot + halfDay;
        if (now() >= next - overlap && !this.row(next, shard)) await this.seed(next, shard);
      } catch { failed = true; }
    }
    if (failed || unchecked) throw new Denied(503);
  }
  async sweep() {
    const { db, now } = this.store;
    db.prepare('DELETE FROM ark_owners WHERE expires<=?').run(now());
    const rows = db.prepare('SELECT * FROM direct_keys WHERE expires<=? ORDER BY expires').all(now());
    let failures = 0;
    for (const row of rows) {
      try {
        const key = await this.lookup(row);
        if (key) {
          if (!Number.isSafeInteger(key.ID)) throw new Denied(503);
          await this.api('DeleteAPIKey', { ProjectName: row.project, ID: key.ID });
        }
        this.cache.delete(row.name);
        db.prepare('DELETE FROM direct_keys WHERE name=?').run(row.name);
      } catch { failures++; } // Keep the row for the next scheduled run.
    }
    if (failures) throw new Denied(503);
  }
}
