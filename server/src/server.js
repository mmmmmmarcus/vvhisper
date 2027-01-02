import http from 'node:http';
import { pathToFileURL } from 'node:url';
import { createHash, randomUUID } from 'node:crypto';
import { chmodSync } from 'node:fs';
import { verifyAttestation } from 'node-app-attest';
import { WebSocketServer, WebSocket } from 'ws';
import { Store } from './store.js';
import { WeeklyQuota } from './weekly.js';
import { appleIdentity } from './apple.js';
import { DirectLeases, volcAPI } from './direct.js';
import { SpeechBudget } from './budget.js';
import { Denied, digest } from './security.js';
import { configuration, handlePost } from './api.js';
export { configuration };
import { MeteredAudio, failureFrame } from './protocol.js';
async function body(request) {
  if (request.headers['content-type']?.split(';')[0] !== 'application/json') throw new Denied(415);
  let bytes = 0; const parts = [];
  for await (const chunk of request) { bytes += chunk.length; if (bytes > 100000) throw new Denied(413); parts.push(chunk); }
  try { const bytes = Buffer.concat(parts); request.bodyHash = createHash("sha256").update(bytes).digest("hex"); const value = JSON.parse(bytes); if (!value || Array.isArray(value) || typeof value !== 'object') throw 0; return value; }
  catch { throw new Denied(400); }
}
function reply(response, status, data) {
  response.writeHead(status, { 'Content-Type': 'application/json', 'Cache-Control': 'no-store', 'X-Content-Type-Options': 'nosniff' });
  response.end(JSON.stringify(data));
}
export function createService(config, dependencies = {}) {
  const store = dependencies.store ?? new Store(config.database, config.secret);
  const quota = new WeeklyQuota(store);
  const identity = dependencies.appleIdentity ?? appleIdentity;
  const leases = dependencies.leases;
  const attest = dependencies.verifyAttestation ?? verifyAttestation;
  const fetchProvider = dependencies.fetch ?? fetch;
  const socketFactory = dependencies.socketFactory ?? ((url, options) => new WebSocket(url, options));
  const connections = new Map();
  const server = http.createServer(async (request, response) => {
    // The deployment proxy must redact bodies, Authorization and query strings too.
    // Do not trust client-supplied X-Forwarded-For. Behind a proxy this is conservatively a shared limit.
    const peer = digest(request.socket.remoteAddress ?? 'unknown', config.secret);
    try {
      if (request.method === 'GET' && request.url === '/health') {
        return reply(response, 200, { status: 'ok', protocol: 2, direct: Boolean(leases) });
      }
      if (request.method !== 'POST' || !['/v1/challenge', '/v1/enroll', '/v1/session/renew', '/v1/ticket', '/v1/android/enroll', '/v1/polish', '/v1/quota', '/v1/direct-keys'].includes(request.url)) throw new Denied(404);
      store.limit(`http:${peer}`, 1, 300, 60);
      const input = await body(request);
      if (request.url === '/v1/quota' || request.url === '/v1/direct-keys') {
        const device = store.authorizeSigned(request.headers.authorization, request.url, request.bodyHash);
        if (request.url === '/v1/direct-keys') {
          if (!leases) throw new Denied(503);
          if (!quota.account(device)) throw new Denied(403);
          quota.check(device);
          return reply(response, 200, await leases.issue(device, input));
        }
        if (input.action === 'bind') {
          store.limit('bind:' + device, 1, 15, 60);
          return reply(response, 200, quota.bind(device, await identity(input)));
        }
        return reply(response, 200, quota.apply(device, input));
      }
      if (config.meteredOnly && (request.url === '/v1/android/enroll' ||
          (request.url === '/v1/enroll' && input.mode !== 'metered'))) throw new Denied(403);
      reply(response, 200, await handlePost({store, quota, config, request, peer, input, attest, fetchProvider}));
    } catch (error) { if (!response.headersSent) reply(response, error instanceof Denied ? error.status : 503, { error: 'Service unavailable' }); }
  });
  server.requestTimeout = 10000; server.headersTimeout = 10000; server.maxHeadersCount = 30;
  const wss = new WebSocketServer({ noServer: true, maxPayload: 32768, perMessageDeflate: false });
  server.on('upgrade', (request, socket, head) => {
    let device, protocol;
    try {
      if (!['/v1/asr/live', '/v1/asr/refined'].includes(request.url)) throw new Denied(404);
      device = store.authorize(request.headers.authorization, request.url);
      quota.check(device);
      let total = 0; for (const value of connections.values()) total += value;
      if (total >= config.concurrency || (connections.get(device) ?? 0) >= 4) throw new Denied(429);
      protocol = new MeteredAudio(store, config, device);
      connections.set(device, (connections.get(device) ?? 0) + 1);
    } catch (error) { socket.end(`HTTP/1.1 ${error instanceof Denied ? error.status : 503} Unavailable\r\nConnection: close\r\n\r\n`); return; }
    let released = false;
    const release = () => { if (!released) { released = true; const remaining = (connections.get(device) ?? 1) - 1; if (remaining > 0) connections.set(device, remaining); else connections.delete(device); } };
    socket.once('close', release);
    wss.handleUpgrade(request, socket, head, client => {
      const endpoint = request.url.endsWith('/refined') ? 'bigmodel_nostream' : 'bigmodel_async';
      const upstream = socketFactory(`wss://openspeech.bytedance.com/api/v3/sauc/${endpoint}`, {
        headers: { 'X-Api-Key': config.seedKey, 'X-Api-Resource-Id': config.resource, 'X-Api-Connect-Id': randomUUID() },
        handshakeTimeout: 7000, maxPayload: 1000000, perMessageDeflate: false, followRedirects: false });
      let queued = [], queuedBytes = 0, closed = false;
      const stop = () => { if (closed) return; closed = true; clearTimeout(deadline); queued = []; release(); client.close(); upstream.close(); };
      const fail = () => { if (client.readyState === WebSocket.OPEN) client.send(failureFrame()); stop(); };
      const deadline = setTimeout(fail, 130000); deadline.unref();
      client.on('message', (data, binary) => {
        try {
          if (!binary) throw new Denied(400);
          const safe = protocol.accept(data);
          if (upstream.readyState === WebSocket.OPEN) {
            if (upstream.bufferedAmount > 512000) throw new Denied(429);
            upstream.send(safe);
          } else if (upstream.readyState === WebSocket.CONNECTING && queuedBytes + safe.length <= 512000) {
            queued.push(safe); queuedBytes += safe.length;
          } else throw new Denied(503);
        } catch { fail(); }
      });
      upstream.on('open', () => { for (const frame of queued) upstream.send(frame); queued = []; queuedBytes = 0; });
      upstream.on('message', (data, binary) => {
        if (closed || client.readyState !== WebSocket.OPEN) return;
        if (!binary || data.length < 4 || data.length > 1000000 || data[1] >> 4 === 15 || client.bufferedAmount > 1000000) { fail(); return; }
        client.send(data, { binary: true });
      });
      upstream.on('error', fail); client.on('error', stop);
      upstream.on('close', stop); client.on('close', stop);
    });
  });
  const cleanup = setInterval(() => store.cleanup(), 60000); cleanup.unref();
  server.on('close', () => { clearInterval(cleanup); for (const socket of wss.clients) socket.terminate(); wss.close(); });
  let busy = false;
  const maintain = async () => {
    if (busy) return;
    busy = true;
    try {
      store.cleanup();
      quota.cleanup();
      await leases?.maintain();
    } catch { console.error('Voice service maintenance failed'); }
    finally { busy = false; }
  };
  const timer = setInterval(maintain, 60000);
  timer.unref();
  server.once('close', () => clearInterval(timer));
  return { server, store, maintain };
}
if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  process.umask(0o077);
  const config = configuration();
  const store = new Store(config.database, config.secret);
  const env = process.env;
  let leases;
  if (env.VOLC_DIRECT_PROJECT) {
    if (!env.VOLC_ACCESS_KEY_ID || !env.VOLC_SECRET_ACCESS_KEY) throw new Error('Missing issuer credentials');
    const api = volcAPI(env);
    const budget = new SpeechBudget(store, env.VOLC_DIRECT_PROJECT, api,
      { day: env.SPEECH_HOURS_PER_DAY, month: env.SPEECH_HOURS_PER_MONTH });
    leases = new DirectLeases(store, env.VOLC_DIRECT_PROJECT, api, env.POOL_ROTATIONS, budget);
    config.meteredOnly = true;
  }
  const { server, maintain } = createService(config, { store, leases });
  if (leases) await maintain();
  if (config.database !== ':memory:') chmodSync(config.database, 0o600);
  server.listen(config.port, config.host, () => console.log('vvhisper service listening'));
}
