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
    const query = 'Action=' + action + '&Version=' + (ark ? '2024-01-01' : '2025-05-20');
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

export class DirectLeases {
  constructor(store, project, api) {
    this.store = store;
    this.project = project;
    this.api = api;
    this.pending = new Map();
    store.db.exec('CREATE TABLE IF NOT EXISTS direct_keys(name TEXT PRIMARY KEY, device TEXT, project TEXT, expires INTEGER, providerID INTEGER)');
  }
  async issue(device, input = {}) {
    // Old keyboards reject anything longer than 15 minutes. Keep their rows separate.
    const slot = input.slot;
    if (Object.keys(input).length && (Object.keys(input).length !== 1 || !Number.isSafeInteger(slot) ||
        slot % 900 !== 0 || slot > this.store.now() + 30 || slot < this.store.now() - 13 * 3600))
      throw new Denied(400);
    if (!this.project) throw new Denied(503);
    this.store.limit('leases:' + device, 1, 6, 60);
    if (slot !== undefined) device = 'halfday:' + device;
    if (this.pending.has(device)) return this.pending.get(device);
    const work = this.create(device, slot);
    this.pending.set(device, work);
    try { return await work; } finally { this.pending.delete(device); }
  }
  async lookup(row) {
    const result = await this.api('ListAPIKeys', { ProjectName: row.project, OnlyAvailable: false });
    const matches = result.APIKeys.filter(item => item.Name === row.name);
    if (matches.length > 1 || (matches.length && row.providerID != null && matches[0].ID !== row.providerID))
      throw new Denied(503);
    if (!matches.length && (result.NextToken || result.TotalCount > result.APIKeys.length)) throw new Denied(503);
    return matches[0];
  }
  async create(device, slot) {
    const ttl = slot === undefined ? 900 : halfDay;
    const { db, now } = this.store;
    const project = this.project;
    if (db.prepare('SELECT name FROM direct_keys WHERE expires<=?').get(now() - 120)) throw new Denied(503);
    let row = db.prepare('SELECT * FROM direct_keys WHERE device=? AND project=? AND expires>? ORDER BY expires DESC LIMIT 1')
      .get(device, project, now() + 180);
    // Rotate once per local morning/evening boundary. Limit overlapping keys
    // even if a client changes time zone repeatedly. Never revoke a live hold.
    if (row && slot !== undefined && row.expires - ttl < slot &&
        db.prepare('SELECT COUNT(*) AS n FROM direct_keys WHERE device=? AND project=? AND expires>?')
          .get(device, project, now()).n < 2) row = undefined;
    if (!row) {
      // Fail closed if cleanup has stopped. Persist intent BEFORE the provider call:
      // even a lost create response must leave a durable target for the sweeper.
      if (db.prepare('SELECT COUNT(*) AS n FROM direct_keys').get().n >= 8) throw new Denied(503);
      this.store.limit('direct-create:' + device, 1, 8, 3600);
      row = { name: 'vv' + randomBytes(12).toString('hex'), expires: now() + ttl, project };
      // A failed create must not poison reuse for the full 12 hours. Reserve
      // a short cleanup window until the provider confirms creation.
      db.prepare('INSERT INTO direct_keys VALUES (?,?,?,?,NULL)').run(row.name, device, project, now() + 120);
      await this.api('CreateAPIKey', { Name: row.name, ProjectName: project });
      db.prepare('UPDATE direct_keys SET expires=? WHERE name=?').run(row.expires, row.name);
    }
    const [key, ark] = await Promise.all([
      this.lookup(row),
      this.api('GetApiKey', { DurationSeconds: row.expires - now(), ResourceType: 'presetendpoint',
        ResourceIds: [model], ProjectName: project })
    ]);
    if (!key?.APIKey || key.Disable || !Number.isSafeInteger(key.ID)) throw new IssuerFailure('lookup', 'unavailable');
    db.prepare('UPDATE direct_keys SET providerID=? WHERE name=?').run(key.ID, row.name);
    const arkExpiry = typeof ark.ExpiredTime === 'string'
      ? Math.floor(Date.parse(ark.ExpiredTime) / 1000) : ark.ExpiredTime;
    const expiresAt = Math.min(row.expires, arkExpiry);
    if (!ark.ApiKey || !Number.isSafeInteger(expiresAt) || expiresAt <= now() + 150) throw new IssuerFailure('ark', 'expiry');
    return { seedKey: key.APIKey, arkKey: ark.ApiKey, expiresAt };
  }
  async sweep() {
    const { db, now } = this.store;
    const rows = db.prepare('SELECT * FROM direct_keys WHERE expires<=? ORDER BY expires').all(now());
    let failures = 0;
    for (const row of rows) {
      try {
        const key = await this.lookup(row);
        if (key) {
          if (!Number.isSafeInteger(key.ID)) throw new Denied(503);
          await this.api('DeleteAPIKey', { ProjectName: row.project, ID: key.ID });
        }
        db.prepare('DELETE FROM direct_keys WHERE name=?').run(row.name);
      } catch { failures++; } // Keep the row for the next scheduled run.
    }
    if (failures) throw new Denied(503);
  }
}
