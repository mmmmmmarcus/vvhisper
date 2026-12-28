// Opt-in live smoke test. Creates five disposable paired identities, issues real
// credentials and opens both WebSockets. No microphone or user content is used.
import { createHash, generateKeyPairSync, randomUUID, sign } from 'node:crypto';
import WebSocket from 'ws';

const origin = process.env.VV_SERVICE_URL;
const pairing = process.env.ANDROID_PAIRING_SECRET;
if (!pairing || !/^https:\/\/[a-z0-9.-]+$/.test(origin ?? '')) throw Error('Missing service configuration');
const seconds = () => Math.floor(Date.now() / 1000);
async function post(path, body, token) {
  const response = await fetch(origin + path, {
    method: 'POST', redirect: 'error', signal: AbortSignal.timeout(15000),
    headers: { 'Content-Type': 'application/json', ...(token && { Authorization: 'Bearer ' + token }) },
    body: JSON.stringify(body)
  });
  if (!response.ok) throw Error(path + ' status ' + response.status);
  return response.json();
}
async function device() {
  const { privateKey, publicKey } = generateKeyPairSync('ec', { namedCurve: 'prime256v1' });
  const { code } = await post('/v1/android/invite', {}, pairing);
  const grant = await post('/v1/android/enroll', {
    mode: 'signed', code, publicKey: publicKey.export({format:'der',type:'spki'}).toString('base64')
  });
  return async input => {
    const now = seconds(), nonce = randomUUID().replaceAll('-', ''), path = '/v1/direct-keys';
    const digest = createHash('sha256').update(JSON.stringify(input)).digest('hex');
    const message = ['vvhisper-request-v2', grant.token, now, nonce, 'POST', path, digest].join('\n');
    const signature = sign('sha256', Buffer.from(message), privateKey).toString('base64');
    const result = await post(path, input, ['v2', grant.token, now, nonce, signature].join('.'));
    if (!result.seedKey || !result.arkKey || !(result.expiresAt > seconds() + 150 && result.expiresAt <= now + 43230))
      throw Error('Invalid lease');
    return result;
  };
}
async function handshake(key, endpoint) {
  return new Promise((resolve, reject) => {
    const ws = new WebSocket('wss://openspeech.bytedance.com/api/v3/sauc/' + endpoint, {
      handshakeTimeout: 15000, followRedirects: false, headers: {
        'X-Api-Key': key, 'X-Api-Resource-Id': 'volc.seedasr.sauc.duration', 'X-Api-Connect-Id': randomUUID()
      }
    });
    ws.on('error', () => reject(Error('Handshake failed: ' + endpoint)));
    ws.on('open', () => { ws.close(); resolve(); });
  });
}
async function main() {
  const slot = Math.floor(seconds()/43200)*43200;
  if (slot + 43200 - seconds() < 180) throw Error('Run outside rollover');
  const devices = [];
  for (let i = 0; i < 5; i++) devices.push(await device());
  const leases = await Promise.all(devices.map(load => load({slot})));
  const seed = new Set(leases.map(r => r.seedKey));
  const ark = new Set(leases.map(r => r.arkKey));
  if (ark.size !== devices.length) throw Error('Pool reuse crossed Ark owners');
  if (seed.size > 4 || (await devices[0]({slot})).seedKey !== leases[0].seedKey) throw Error('Pool reuse failed');
  const legacy = await devices[0]({});
  if (legacy.expiresAt > seconds() + 930) throw Error('Legacy expiry failed');
  console.log('Devices', leases.length, 'speech keys', seed.size, 'Ark responses with distinct keys', ark.size);
  for (const endpoint of ['bigmodel_async', 'bigmodel_nostream']) await handshake(leases[0].seedKey, endpoint);
  console.log('Both provider handshakes passed');
}
main().catch(error => {
  console.error(/^(\/v1\/|Invalid lease|Handshake failed|Pool reuse|Legacy expiry|Run outside)/.test(error.message)
    ? error.message : 'Pool check unavailable');
  process.exitCode = 1;
});
