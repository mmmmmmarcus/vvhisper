import test from 'node:test';
import assert from 'node:assert/strict';
import { Store, Denied } from '../src/security.js';
import { AudioProtocol, frame, MAX_AUDIO } from '../src/protocol.js';
import { createService, configuration } from '../src/server.js';

const key = 'synthetic-test-secret-not-a-real-key-123456789';
test('tokens expire, reject forgery, and stop immediately on revocation', () => {
  let time = 1000; const store = new Store(':memory:', key, () => time);
  try {
    const grant = store.enroll('device');
    assert.equal(store.authorize(`Bearer ${grant.token}`), 'device');
    assert.throws(() => store.authorize(`Bearer ${grant.token}x`), Denied);
    assert.throws(() => store.authorize(`Bearer ${grant.token.split('.')[0]}.` + '0'.repeat(64)), Denied);
    time += 600; assert.throws(() => store.authorize(`Bearer ${grant.token}`), Denied);
    const next = store.refresh(grant.refreshToken); assert.equal(store.authorize(`Bearer ${next.token}`), 'device');
    store.revoke('device'); assert.throws(() => store.authorize(`Bearer ${next.token}`), Denied);
    assert.throws(() => store.refresh(grant.refreshToken), Denied);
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
    validations++; assert.equal(value.allowDevelopmentEnvironment, false); assert.equal(value.authenticatorExtensions.required, true);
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
    const enrollment = await post('/v1/enroll', { challenge, keyId: 'test-key', attestation: Buffer.from('synthetic-valid-proof').toString('base64') });
    assert.equal(enrollment.status, 200); assert.equal(validations, 1);
    assert.equal((await post('/v1/enroll', { challenge, keyId: 'test-key', attestation: 'YQ==' })).status, 401);
    assert.equal((await post('/v1/polish', { text: 'hello', operation: 'polish', dictionary: ['Codex'], url: 'https://evil.invalid' }, enrollment.value.token)).value.text, 'Hello');
    assert.equal((await post('/v1/polish', { text: 'hello', operation: 'polish' }, enrollment.value.token)).status, 429);
    assert.equal(calls, 1);
  } finally { await new Promise(resolve => server.close(resolve)); store.close(); }
});
