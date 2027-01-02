import test from 'node:test';
import assert from 'node:assert/strict';
import { Store } from '../src/store.js';
import { Denied } from '../src/security.js';
import { MeteredAudio, AudioProtocol, frame, MAX_AUDIO } from '../src/protocol.js';
import { createService, configuration } from '../src/server.js';

const key = 'synthetic-test-secret-not-a-real-key-123456789';
import { createHash, generateKeyPairSync, sign } from 'node:crypto';
const pair = generateKeyPairSync('ec', { namedCurve: 'prime256v1' });
const publicKey = pair.publicKey.export({ type: 'spki', format: 'der' }).toString('base64');
const hash = body => createHash('sha256').update(JSON.stringify(body)).digest('hex');
test('24 hour grants, operation binding, single use, expiry, possession and revocation', () => {
  let time = 1000; const store = new Store(':memory:', key, () => time);
  try {
    const grant = store.enroll(publicKey), auth = 'Bearer ' + grant.token;
    const path = '/v1/asr/live', issue = () => 'Bearer ' + store.ticket(auth, path, '').ticket;
    assert.equal(grant.expiresAt, time + 86400);
    const first = issue();
    assert.throws(() => store.authorize(auth, path), Denied);
    assert.throws(() => store.authorize(first + 'x', path), Denied);
    assert.throws(() => store.authorize(first, '/v1/asr/refined'), Denied);
    const device = store.authorize(first, path);
    assert.throws(() => store.authorize(first, path), Denied);
    const expired = issue(); time += 60;
    assert.throws(() => store.authorize(expired, path), Denied);
    time = grant.expiresAt - 1; const last = issue(); time++;
    assert.throws(() => store.authorize(last, path), Denied);
    assert.throws(issue, Denied);
    const sig = sign('sha256', Buffer.from('vvhisper-renew-v1:test'), pair.privateKey).toString('base64');
    assert.throws(() => store.renew(publicKey, 'other', sig), Denied);
    const next = store.renew(publicKey, 'test', sig);
    const ticket = store.ticket('Bearer ' + next.token, path, '').ticket;
    store.revoke(device);
    assert.throws(() => store.authorize('Bearer ' + ticket, path), Denied);
    assert.throws(() => store.renew(publicKey, 'test', sig), Denied);
    const invite = store.invite(); store.consumeInvite(invite);
    assert.throws(() => store.consumeInvite(invite), Denied);
    const stale = store.invite(); time += 600;
    assert.throws(() => store.consumeInvite(stale), Denied);
  } finally { store.close(); }
});
test('one-use challenges are peer bound and expire', () => {
  let time = 1000; const store = new Store(':memory:', key, () => time);
  try {
    const challenge = store.challenge('a'); store.consumeChallenge(challenge, 'a');
    assert.throws(() => store.consumeChallenge(challenge, 'a'), Denied);
    assert.throws(() => store.consumeChallenge(store.challenge('a'), 'b'), Denied);
    const expired = store.challenge('a'); time += 120; assert.throws(() => store.consumeChallenge(expired, 'a'), Denied);
  } finally { store.close(); }
});
test('hard budget is atomic and resets only in the next window', () => {
  let time = 1; const store = new Store(':memory:', key, () => time);
  try {
    for (let i = 0; i < 5; i++) store.limit('audio', 120, 600);
    for (let i = 0; i < 3; i++) assert.throws(() => store.limit('audio', 120, 600), e => e.status === 429);
    time = 86400; store.limit('audio', 120, 600);
  } finally { store.close(); }
});
test('client cannot choose provider model, URL, user identity, or excessive dictionary', () => {
  const protocol = new AudioProtocol();
  const safe = protocol.accept(frame(1, 0, 1, Buffer.from(JSON.stringify({ user: { uid: 'attacker' }, request: { model_name: 'expensive', url: 'https://evil.invalid' } }))));
  const parsed = JSON.parse(safe.subarray(8));
  assert.equal(parsed.user.uid, 'vvhisper'); assert.equal(parsed.request.model_name, 'bigmodel'); assert.equal(parsed.request.url, undefined);
  assert.throws(() => protocol.accept(frame(1, 0, 1, Buffer.from('{}'))), Denied);
  const excessive = new AudioProtocol();
  const dictionary = { request: { corpus: { context: JSON.stringify({ hotwords: Array(101).fill({ word: 'a' }) }) } } };
  assert.throws(() => excessive.accept(frame(1, 0, 1, Buffer.from(JSON.stringify(dictionary)))), Denied);
});
test('audio caps, malformed framing, duplicate final, and compressed input are rejected', () => {
  const make = () => { const p = new AudioProtocol(); p.accept(frame(1, 0, 1, Buffer.from('{}'))); return p; };
  const p = make(); for (let sent = 0; sent < MAX_AUDIO; sent += 3200) p.accept(frame(2, 0, 0, Buffer.alloc(3200)));
  assert.throws(() => p.accept(frame(2, 0, 0, Buffer.alloc(2))), Denied);
  const q = make(); q.accept(frame(2, 2, 0, Buffer.alloc(0))); assert.throws(() => q.accept(frame(2, 2, 0, Buffer.alloc(0))), Denied);
  const malformed = frame(2, 0, 0, Buffer.alloc(2)); malformed[2] = 1;
  assert.throws(() => make().accept(malformed), Denied);
  assert.throws(() => make().accept(frame(2, 0, 0, Buffer.alloc(3))), Denied);
});
test('production configuration refuses absent secrets or budgets', () => {
  assert.throws(() => configuration({}), /SESSION_SECRET/);
  assert.throws(() => configuration({ SESSION_SECRET: key, SEED_API_KEY: 'test', ARK_API_KEY: 'test' }), /AUDIO_SECONDS_PER_DAY/);
});
test('HTTP enrollment validates attestation; provider secrets never leave the service', async () => {
  const store = new Store(':memory:', key); let validations = 0, calls = 0;
  const config = { secret: key, team: 'TESTTEAM', bundle: 'com.vvhisper.ios', polishDevice: 1, polishDaily: 10, arkKey: 'synthetic-provider-secret' };
  const { server } = createService(config, { store, verifyAttestation: value => {
    validations++;
    assert.ok(value.challenge.endsWith(':' + publicKey)); assert.equal(value.allowDevelopmentEnvironment, false); assert.equal(value.authenticatorExtensions.required, true);
    assert.deepEqual(value.authenticatorExtensions.allowedValidationCategories, [2, 4]);
    if (value.attestation.toString() !== 'synthetic-valid-proof') throw Error('private diagnostic');
    return { keyId: value.keyId };
  }, fetch: async (url, options) => {
    calls++; assert.equal(url, 'https://ark.cn-beijing.volces.com/api/v3/chat/completions');
    assert.equal(options.headers.Authorization, 'Bearer synthetic-provider-secret');
    const body = JSON.parse(options.body); assert.deepEqual(JSON.parse(body.messages[1].content), { transcript: 'hello', dictionary: ['Codex'] }); assert.equal(body.tools, undefined);
    return new Response(JSON.stringify({ choices: [{ finish_reason: 'stop', message: { content: '{"text":"Hello"}' } }] }));
  } });
  await new Promise(resolve => server.listen(0, '127.0.0.1', resolve));
  const origin = `http://127.0.0.1:${server.address().port}`;
  const post = async (path, body, token) => {
    const response = await fetch(origin + path, { method: 'POST', headers: { 'Content-Type': 'application/json', ...(token ? { Authorization: `Bearer ${token}` } : {}) }, body: JSON.stringify(body) });
    const value = await response.json(); assert.ok(!JSON.stringify(value).includes(config.arkKey)); return { status: response.status, value };
  };
  try {
    assert.equal((await post('/v1/polish', { text: 'hello', operation: 'polish' })).status, 401);
    const challenge = (await post('/v1/challenge', {})).value.challenge;
    const enrollment = await post('/v1/enroll', { challenge, publicKey, keyId: 'test-key', attestation: Buffer.from('synthetic-valid-proof').toString('base64') });
    assert.equal(enrollment.status, 200); assert.equal(validations, 1);
    assert.equal((await post('/v1/enroll', { challenge, publicKey, keyId: 'test-key', attestation: 'YQ==' })).status, 401);
    const path = '/v1/polish', body = { text: 'hello', operation: 'polish', dictionary: ['Codex'], url: 'https://evil.invalid' };
    const issue = async () => (await post('/v1/ticket', { path, hash: hash(body) }, enrollment.value.token)).value.ticket;
    const once = await issue();
    assert.equal((await post(path, { ...body, operation: 'translate' }, once)).status, 401);
    const results = await Promise.all([post(path, body, once), post(path, body, once)]);
    assert.deepEqual(results.map(r => r.status).sort(), [200, 401]);
    assert.equal(results.find(r => r.status === 200).value.text, 'Hello');
    assert.equal((await post(path, body, await issue())).status, 429);
    assert.equal(calls, 1);
  } finally { await new Promise(resolve => server.close(resolve)); store.close(); }
});

test('short holds reserve 10 seconds per stream and reject PCM over the budget', () => {
  const store = new Store(':memory:', key);
  try {
    const stream = new MeteredAudio(store, { audioDevice: 10, audioDaily: 100 }, 'device');
    stream.accept(frame(1, 0, 1, Buffer.from('{}')));
    for (let i = 0; i < 100; i++) stream.accept(frame(2, 0, 0, Buffer.alloc(3200)));
    assert.throws(() => stream.accept(frame(2, 2, 0, Buffer.alloc(2))), error => error.status === 429);
  } finally { store.close(); }
});

test('signed sessions require possession, fresh nonce, exact route and bytes, and cannot issue legacy tickets', () => {
  let now = 1800000000;
  const store = new Store(':memory:', key, () => now);
  try {
    const grant = store.enroll(publicKey, true);
    assert.equal(grant.expiresAt, now + 43200);
    const live = '/v1/asr/live', refined = '/v1/asr/refined', edit = '/v1/polish';
    const proof = (path, body = '', nonce = 'a'.repeat(32), time = now, signer = pair.privateKey) => {
      const message = ['vvhisper-request-v2', grant.token, time, nonce, body ? 'POST' : 'GET', path, body].join('\n');
      const signature = sign('sha256', Buffer.from(message), signer).toString('base64');
      return 'Bearer ' + ['v2', grant.token, time, nonce, signature].join('.');
    };
    assert.throws(() => store.ticket('Bearer ' + grant.token, live, ''), Denied);
    const wrong = generateKeyPairSync('ec', { namedCurve: 'prime256v1' });
    assert.throws(() => store.authorize(proof(live, '', undefined, now, wrong.privateKey), live), Denied);
    assert.throws(() => store.authorize(proof(live, '', undefined, now + 31), live), Denied);
    assert.throws(() => store.authorize(proof(live, '', undefined, now - 60), live), Denied);
    const first = proof(live);
    assert.throws(() => store.authorize(first, refined), Denied);
    const device = store.authorize(first, live);
    assert.throws(() => store.authorize(first, live), Denied);
    assert.throws(() => store.authorize(proof(refined), refined), Denied);
    assert.equal(store.authorize(proof(refined, '', 'b'.repeat(32)), refined), device);
    const body = hash({ text: 'synthetic' }), signed = proof(edit, body, 'c'.repeat(32));
    assert.throws(() => store.authorize(signed, edit, hash({ text: 'changed' })), Denied);
    assert.equal(store.authorize(signed, edit, body), device);
    const direct = '/v1/direct-keys', leaseProof = proof(direct, hash({}), 'f'.repeat(32));
    assert.throws(() => store.authorizeSigned(leaseProof, edit, hash({})), Denied);
    assert.equal(store.authorizeSigned(leaseProof, direct, hash({})), device);
    assert.throws(() => store.authorizeSigned(leaseProof, direct, hash({})), Denied);
    const sig = sign('sha256', Buffer.from('vvhisper-renew-v2:test'), pair.privateKey).toString('base64');
    assert.throws(() => store.renew(publicKey, 'test', sig), Denied);
    assert.equal(store.renew(publicKey, 'test', sig, true).signed, true);
    now = grant.expiresAt;
    assert.throws(() => store.authorize(proof(live, '', 'd'.repeat(32)), live), Denied);
    now--;
    store.revoke(device);
    assert.throws(() => store.authorize(proof(live, '', 'e'.repeat(32)), live), Denied);
  } finally { store.close(); }
});

test('Node metered enrollment gates direct leases and editing by verified weekly quota', async t => {
  const store = new Store(':memory:', key);
  let paid = false, issued = 0;
  const { server } = createService({ secret: key, meteredOnly: true }, {
    store, verifyAttestation: ({ keyId }) => ({ keyId }),
    appleIdentity: async () => ({ account: 'test-account', proUntil: paid ? store.now() + 1200 : 0 }),
    leases: { issue: async () => ({ issued: ++issued }) }
  });
  await new Promise(resolve => server.listen(0, '127.0.0.1', resolve));
  t.after(async () => {
    await new Promise(resolve => server.close(resolve));
    store.close();
  });
  const origin = 'http://127.0.0.1:' + server.address().port;
  let token, sequence = 0;
  async function post(path, body) {
    const headers = { 'Content-Type': 'application/json' };
    if (token) {
      const now = store.now(), id = (++sequence).toString(16).padStart(32, '0');
      const msg = ['vvhisper-request-v2', token, now, id, 'POST', path, hash(body)].join('\n');
      headers.Authorization = 'Bearer ' + ['v2', token, now, id, sign('sha256', Buffer.from(msg), pair.privateKey).toString('base64')].join('.');
    }
    return fetch(origin + path, { method: 'POST', body: JSON.stringify(body), headers });
  }
  const quota = '/v1/quota', keys = '/v1/direct-keys';
  assert.equal((await post('/v1/enroll', { mode: 'signed' })).status, 403);
  assert.equal((await post(keys, {})).status, 401);
  const { challenge } = await (await post('/v1/challenge', {})).json();
  const grant = await post('/v1/enroll', { challenge, mode: 'metered', publicKey, keyId: 'test', attestation: 'YQ==' });
  assert.equal(grant.status, 200);
  token = (await grant.json()).token;
  assert.equal((await post(keys, {})).status, 403);
  assert.equal((await post(quota, { action: 'bind' })).status, 200);
  assert.equal((await post(keys, {})).status, 200);
  const id = 'b'.repeat(32);
  assert.equal((await post(quota, { action: 'begin', id })).status, 200);
  assert.equal((await post(quota, { action: 'finish', id, units: 500 })).status, 200);
  assert.equal((await post(keys, {})).status, 429);
  assert.equal((await post('/v1/polish', {})).status, 429);
  assert.equal(issued, 1);
  paid = true;
  assert.equal((await post(quota, { action: 'bind' })).status, 200);
  assert.equal((await post(keys, {})).status, 200);
  assert.equal(issued, 2);
});
