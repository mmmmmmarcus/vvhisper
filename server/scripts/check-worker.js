import { generateKeyPairSync, createHash, sign } from 'node:crypto';
import assert from 'node:assert/strict';

const origin = process.env.VV_SERVICE_URL ?? 'http://127.0.0.1:8789';
const local = origin === 'http://127.0.0.1:8789';
if (!local && !/^https:\/\/[a-z0-9.-]+$/.test(origin)) throw Error('Invalid service origin');
const admin = local ? 'synthetic-pairing-key-not-for-production' : process.env.ANDROID_PAIRING_SECRET;
if (!admin) throw Error('Pairing unavailable');
async function post(route, input, token, status = 200) {
  const response = await fetch(origin + route, { method: 'POST', redirect: 'error',
    headers: { 'Content-Type': 'application/json', ...(token && {Authorization: 'Bearer ' + token}) },
    body: JSON.stringify(input) });
  assert.equal(response.status, status, route + ' status ' + response.status);
  return response.json();
}
const { privateKey, publicKey: key } = generateKeyPairSync('ec', {namedCurve: 'prime256v1'});
const publicKey = key.export({format: 'der',type:'spki'}).toString('base64');
const {code} = await post('/v1/android/invite', {}, admin);
const enrollment = await post('/v1/android/enroll', {code,publicKey});
await post('/v1/android/enroll', {code,publicKey}, null, 401);
assert.ok(Math.abs(enrollment.expiresAt - Date.now()/1000 - 86400) < 60);
const {challenge} = await post('/v1/challenge', {});
const signature = sign('sha256',Buffer.from('vvhisper-renew-v1:' + challenge),privateKey).toString('base64');
const {token} = await post('/v1/session/renew', {challenge,signature,publicKey});
await post('/v1/session/renew', {challenge,signature,publicKey}, null, 401);
for (const path of ['/v1/asr/live','/v1/asr/refined']) {
  const reply = await post('/v1/ticket', {path,hash:''},token);
  assert.ok(reply.ticket);
}
const path = '/v1/polish', input = {operation:'translate', text:'明天见。',dictionary:[]};
const hash = createHash('sha256').update(JSON.stringify(input)).digest('hex');
const {ticket} = await post('/v1/ticket', {path,hash},token);
await post(path,{...input,text:'changed'},ticket,401);
const result = await post(path,input,ticket,local ? 503 : 200);
if (!local) assert.match(result.text, /[a-z]/i);
await post(path,input,ticket,401);
console.log('Passed enrollment, renewal, ticket scope, body binding and replay checks.');

const next = (await post('/v1/challenge', {})).challenge;
const proof = sign('sha256', Buffer.from('vvhisper-renew-v2:' + next), privateKey).toString('base64');
const grant = await post('/v1/session/renew', {challenge: next, signature: proof, publicKey, mode:'signed'});
assert.equal(grant.signed, true);
await post('/v1/ticket', {path, hash}, grant.token, 401);
function signed(route, digest = '') {
  const now = Math.floor(Date.now()/1000);
  const nonce = crypto.randomUUID().replaceAll('-', '');
  const message = ['vvhisper-request-v2', grant.token, now, nonce, digest ? 'POST' : 'GET', route, digest].join('\n');
  const signature = sign('sha256', Buffer.from(message), privateKey).toString('base64');
  return ['v2', grant.token, now, nonce, signature].join('.');
}
const authorization = signed(path, hash);
await post(path, {...input, text:'changed'}, authorization, 401);
const translated = await post(path, input, authorization, local ? 503 : 200);
if (!local) assert.match(translated.text, /[a-z]/i);
await post(path, input, authorization, 401);
if (!local) {
  const {default: WebSocket} = await import('ws');
  await Promise.all(['/v1/asr/live', '/v1/asr/refined'].map(route => new Promise((resolve, reject) => {
    const ws = new WebSocket(origin.replace('https:', 'wss:') + route, {
      handshakeTimeout: 15000, headers: { Authorization: 'Bearer ' + signed(route) }
    });
    ws.on('error', () => reject(Error('Upgrade failed: ' + route)));
    ws.on('open', () => { ws.close(); resolve(); });
  })));
}
console.log('Passed signed renewal, legacy isolation, edit integrity, replay and direct authorization checks.');
