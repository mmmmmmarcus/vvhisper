import { publicPage } from "./public.js";
import { WeeklyQuota } from './weekly.js';
import { appleIdentity } from './apple.js';
import { DirectLeases, IssuerFailure, volcAPI } from './direct.js';
import { SpeechBudget } from './budget.js';
import { DurableObject } from 'cloudflare:workers';
import { createHash, randomUUID } from 'node:crypto';
import { verifyAttestation } from 'node-app-attest';
import { configuration, handlePost } from './api.js';
import { Denied, SessionStore, digest } from './security.js';
import { MeteredAudio, failureFrame } from './protocol.js';

const json = (data, status = 200) => Response.json(data, { status, headers: { 'Cache-Control': 'no-store' } });
const unavailable = error => json({ error: 'Service unavailable' }, error instanceof Denied ? error.status : 503);
const paths = new Set(['/v1/quota', '/v1/direct-keys', '/v1/android/invite', '/v1/challenge', '/v1/enroll', '/v1/android/enroll', '/v1/session/renew', '/v1/ticket', '/v1/polish']);
export default {
  async scheduled(_event, env) {
    await env.GATE.getByName('voice-v1').sweepKeys();
  },
  async fetch(request, env) {
    try {
      const url = new URL(request.url);
      if (request.method === "GET" && url.protocol === "https:") {
        const page = publicPage(url.pathname);
        if (page) return page;
      }
      if (url.search || (url.protocol !== 'https:' && url.hostname !== '127.0.0.1')) throw new Denied(400);
      if (url.pathname === '/health') {
        configuration(env);
        return json({ status: 'ok', protocol: 2 });
      }
      if (!paths.has(url.pathname) && !['/v1/asr/live', '/v1/asr/refined'].includes(url.pathname)) throw new Denied(404);
      return await env.GATE.getByName('voice-v1').fetch(request);
    } catch (error) {
      return unavailable(error);
    }
  }
};

// One SQLite authority for atomic redemption across all edges, including concurrent upgrades.
class DurableDatabase {
  constructor(storage) { this.storage = storage; this.sql = storage.sql; }
  transactionSync(fn) { return this.storage.transactionSync(fn); }
  exec(sql) { this.sql.exec(sql); }
  prepare(sql) {
    return {
      all: (...args) => this.sql.exec(sql, ...args).toArray(),
      get: (...args) => this.sql.exec(sql, ...args).toArray()[0],
      run: (...args) => ({ changes: this.sql.exec(sql, ...args).rowsWritten })
    };
  }
}

export class VoiceGate extends DurableObject {
  constructor(ctx, env) {
    super(ctx, env);
    this.config = configuration(env);
    this.store = new SessionStore(new DurableDatabase(ctx.storage), this.config.secret);
    this.quota = new WeeklyQuota(this.store);
    const api = volcAPI(env);
    this.budget = new SpeechBudget(this.store, env.VOLC_DIRECT_PROJECT, api,
      { day: env.SPEECH_HOURS_PER_DAY, month: env.SPEECH_HOURS_PER_MONTH });
    this.leases = new DirectLeases(this.store, env.VOLC_DIRECT_PROJECT, api, env.POOL_ROTATIONS, this.budget);
    this.connections = new Map();
    this.cleanupAt = 0;
  }
  async sweepKeys() {
    this.store.cleanup();
    this.quota.cleanup();
    try { await this.leases.maintain(); }
    // Aggregate hours only. Visible in wrangler tail, not stored.
    finally { console.log(JSON.stringify({ speechBudget: { ...this.budget.state(), stopped: this.budget.blocked, failure: this.budget.failure } })); }
  }
  async fetch(request) {
    try {
      const { store, config } = this;
      if (Date.now() >= this.cleanupAt) {
        store.cleanup(); this.quota.cleanup();
        this.cleanupAt = Date.now() + 60000;
      }
      const peer = digest(request.headers.get('CF-Connecting-IP') || 'shared', config.secret);
      const url = new URL(request.url).pathname;
      const authorization = request.headers.get('Authorization');
      if (!paths.has(url)) return await this.stream(request, url, authorization);
      if (request.method !== 'POST' || request.headers.get('Content-Type')?.split(';')[0] !== 'application/json') throw new Denied(415);
      store.limit('http:' + peer, 1, 300, 60);
      if (url === '/v1/android/invite') {
        const admin = this.env.ANDROID_PAIRING_SECRET;
        if (!admin || admin.length < 32 || !authorization ||
            digest(authorization, config.secret) !== digest('Bearer ' + admin, config.secret)) throw new Denied();
        store.limit('invites', 1, 20, 3600);
        return json({ code: store.invite() });
      }
      const chunks = [];
      let size = 0;
      for await (const chunk of request.body ?? []) {
        size += chunk.length;
        if (size > 100000) throw new Denied(413);
        chunks.push(Buffer.from(chunk));
      }
      const data = Buffer.concat(chunks);
      let input;
      try { input = JSON.parse(data); } catch { throw new Denied(400); }
      if (!input || typeof input !== 'object' || Array.isArray(input)) throw new Denied(400);
      const bodyHash = createHash('sha256').update(data).digest('hex');
      if (url === '/v1/quota') {
        const device = store.authorizeSigned(authorization, url, bodyHash);
        if (input.action === 'bind') {
          store.limit('bind:' + device, 1, 15, 60);
          return json(this.quota.bind(device, await appleIdentity(input)));
        }
        return json(this.quota.apply(device, input));
      }
      if (url === '/v1/direct-keys') {
        const device = store.authorizeSigned(authorization, url, bodyHash);
        this.quota.check(device);
        try { return json(await this.leases.issue(device, input)); }
        catch (error) {
          if (error instanceof IssuerFailure) return json({ error: 'Service unavailable', stage: error.stage }, 503);
          throw error;
        }
      }
      return json(await handlePost({ config, store, quota: this.quota, request: { url, headers: { authorization }, bodyHash },
        input, peer, attest: verifyAttestation, fetchProvider: fetch }));
    } catch (error) {
      return unavailable(error);
    }
  }
  async stream(request, path, authorization) {
    if (request.method !== 'GET' || request.headers.get('Upgrade')?.toLowerCase() !== 'websocket') throw new Denied(400);
    const { store, config, connections } = this;
    const device = store.authorize(authorization, path);
    this.quota.check(device);
    if (connections.size >= config.concurrency || [...connections.values()].filter(d => d === device).length >= 4) throw new Denied(429);
    const protocol = new MeteredAudio(store, config, device);
    const id = randomUUID();
    connections.set(id, device);
    const [remote, client] = Object.values(new WebSocketPair());
    let upstream, timer;
    const stop = () => {
      if (!connections.delete(id)) return;
      clearTimeout(timer);
      try { client.close(1000); } catch {}
      try { upstream?.close(1000); } catch {}
    };
    try {
      const endpoint = path.endsWith('/refined') ? 'bigmodel_nostream' : 'bigmodel_async';
      const response = await fetch('https://openspeech.bytedance.com/api/v3/sauc/' + endpoint, {
        headers: { Upgrade: 'websocket', 'X-Api-Key': config.seedKey,
          'X-Api-Resource-Id': config.resource, 'X-Api-Connect-Id': id },
        redirect: 'manual', signal: AbortSignal.timeout(7000)
      });
      upstream = response.webSocket;
      if (!upstream) throw new Denied(502);
      for (const socket of [upstream, client]) {
        socket.binaryType = 'arraybuffer';
        socket.addEventListener('close', stop);
        socket.addEventListener('error', stop);
      }
      client.addEventListener('message', ({ data }) => {
        try {
          if (!(data instanceof ArrayBuffer) || data.byteLength > 32768) throw new Denied();
          upstream.send(protocol.accept(Buffer.from(data)));
        } catch { stop(); }
      });
      upstream.addEventListener('message', ({ data }) => {
        try {
          if (!(data instanceof ArrayBuffer) || data.byteLength < 4 || data.byteLength > 1000000 || new Uint8Array(data)[1] >> 4 === 15) {
            client.send(failureFrame()); stop(); return;
          }
          client.send(data);
        } catch { stop(); }
      });
      timer = setTimeout(stop, 130000);
      client.accept(); upstream.accept();
      return new Response(null, { status: 101, webSocket: remote });
    } catch (error) { stop(); throw error; }
  }
}
