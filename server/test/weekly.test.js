import test from 'node:test';
import assert from 'node:assert/strict';
import { Store } from '../src/store.js';
import { WeeklyQuota } from '../src/weekly.js';
import { appleIdentity } from '../src/apple.js';
import { Denied } from '../src/security.js';

test('shared account, single active hold, bounded overshoot and Monday rollover', () => {
  let now = Date.parse('2027-01-03T15:59:59Z') / 1000;
  const store = new Store(':memory:', 'synthetic-test-secret'.repeat(2), () => now);
  const q = new WeeklyQuota(store);
  const id = 'a'.repeat(32), other = 'b'.repeat(32);
  const begin = { action: 'begin', id }, finish = { action: 'finish', id, units: 499 };
  const identity = { account: 'Production:test', proUntil: 0 };
  assert.throws(() => q.apply('A', begin), Denied);
  q.requireBinding('A');
  assert.throws(() => q.check('A'), Denied);
  assert.throws(() => q.apply('A', begin), Denied);
  q.check('legacy');
  for (const device of ['A','B']) q.bind(device, identity);
  assert.throws(() => q.bind('A', { ...identity, account: 'other' }), Denied);
  assert.equal(q.apply('A', begin).allowed, true);
  assert.throws(() => q.apply('B', { ...begin, id: other }), Denied);
  assert.throws(() => q.apply('B', finish), Denied);
  for (const units of [-1, 501, '1', 1.5]) assert.throws(() => q.apply('A', { ...finish, units }), Denied);
  assert.equal(q.apply('A', finish).used, 499);
  assert.equal(q.apply('A', { ...finish, units: 0 }).used, 499);
  assert.equal(q.apply('B', { ...begin, id: other }).used, 499);
  assert.equal(q.apply('B', { ...finish, id: other }).used, 500);
  assert.equal(q.apply('A', begin).allowed, false);
  assert.throws(() => q.check('A'), Denied);
  q.bind('A', { ...identity, proUntil: now + 1 });
  q.check('A');
  now++;
  assert.deepEqual(q.status('A'), { used: 0, pro: false, reset: now + 604800 });
  q.cleanup(); store.close();
});

test('only Apple-signed matching purchases unlock Pro', async () => {
  await assert.rejects(appleIdentity({ app:'not-a-transaction' }), Denied);
  const valid = { appTransactionId:'123', productId:'com.vvhisper.ios.pro.monthly', expiresDate: 2000000000000 };
  const verify = update => () => ({
    verifyAndDecodeAppTransaction: async () => ({ appTransactionId:'123' }),
    verifyAndDecodeTransaction: async () => ({ ...valid, ...update })
  });
  const request = { app: 'fixture', subscription:'fixture' };
  assert.equal((await appleIdentity(request, verify())).proUntil, 2000000000);
  for (const change of [{ productId:'unknown' }, { appTransactionId:'124' }, { revocationDate:10 }, { isUpgraded:true }])
    await assert.rejects(appleIdentity(request, verify(change)), Denied);
});

import { generateKeyPairSync, createHash, sign } from 'node:crypto';
import { handlePost } from '../src/api.js';

test('a metered App Attest enrollment needs a verified binding, and every quota call spends one signature', async () => {
  const store = new Store(':memory:', 'synthetic-test-secret'.repeat(2));
  const quota = new WeeklyQuota(store);
  const pair = generateKeyPairSync('ec', { namedCurve:'prime256v1' });
  const publicKey = pair.publicKey.export({ type:'spki', format:'der' }).toString('base64');
  const challenge = store.challenge('test');
  const grant = await handlePost({store, quota, config:{}, peer:'test', request:{url:'/v1/enroll'},
    input:{mode:'metered', publicKey, keyId:'fixture', challenge, attestation:'YQ=='},
    attest: args => {
      assert.equal(args.challenge, 'vvhisper-enroll-v3:' + challenge + ':' + publicKey);
      return { keyId:'fixture' };
    }});
  const path = '/v1/quota', nonce = 'c'.repeat(32), timestamp = store.now();
  const hash = createHash('sha256').update('{"action":"status"}').digest('hex');
  const payload = ['vvhisper-request-v2',grant.token,timestamp,nonce,'POST',path,hash].join('\n');
  const sig = sign('sha256',Buffer.from(payload),pair.privateKey).toString('base64');
  const auth = 'Bearer ' + ['v2',grant.token,timestamp,nonce,sig].join('.');
  assert.throws(() => store.authorizeSigned(auth,path,'0'.repeat(64)), Denied);
  const device = store.authorizeSigned(auth,path,hash);
  assert.throws(() => store.authorizeSigned(auth,path,hash), Denied);
  assert.throws(() => quota.check(device), Denied);
  quota.bind(device, { account:'Production:fixture', proUntil:0 });
  quota.check(device);
  store.close();
});

test('only current free total survives completion, migration, retries and rollover', () => {
  let now = Date.parse('2027-01-03T15:50:00Z') / 1000;
  const store = new Store(':memory:', 'synthetic-test-secret'.repeat(2), () => now);
  try {
    let q = new WeeklyQuota(store);
    const user = { account: 'Production:fixture', proUntil: 0 };
    const period = q.bind('A', user).reset - 604800;
    const { account } = q.account('A');
    const count = table => store.db.prepare('SELECT COUNT(*) AS n FROM ' + table).get().n;
    const insert = store.db.prepare('INSERT INTO quota_holds VALUES(?,?,?,?,?,?,?)');
    insert.run('a'.repeat(32), 'A', account, period, now, 30, 0);
    insert.run('b'.repeat(32), 'A', account, period, now, 90, 1);
    q = new WeeklyQuota(store);
    assert.equal(q.status('A').used, 30);
    assert.equal(count('quota_holds'), 0);
    for (const paid of [false, true]) {
      if (paid) q.bind('A', { ...user, proUntil: now + 180 });
      const id = (paid ? 'd' : 'c').repeat(32);
      q.apply('A', {action: 'begin', id});
      for (let i = 0; i < 2; i++) {
        assert.equal(q.apply('A', {action: 'finish', id, units: 45}).used, 75);
        assert.equal(count('quota_holds'), 0);
        assert.throws(() => q.apply('A', {action: 'begin', id}), Denied);
      }
    }
    q.apply('A', {action:'begin', id:'e'.repeat(32)});
    now += 161;
    q.cleanup();
    assert.equal(count('quota_holds'), 0);
    const id = 'f'.repeat(32);
    q.apply('A', {action:'begin', id});
    now = period + 604800;
    q.cleanup();
    assert.equal(q.apply('A', {action:'finish', id, units: 30}).used, 0);
    assert.equal(count('quota_totals'), 0);
    assert.equal(count('quota_holds'), 0);
  } finally { store.close(); }
});
