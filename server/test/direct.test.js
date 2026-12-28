import test from 'node:test';
import assert from 'node:assert/strict';
import { DirectLeases, shardFor } from '../src/direct.js';
import { Store } from '../src/store.js';

function fixture(t) {
  let now = start;
  const store = new Store(':memory:', 'x'.repeat(32), () => now);
  t.after(() => store.close());
  const keys = [{ Name: 'unrelated', ID: 1, APIKey: 'other' }];
  let next = 2, ark = 0;
  const state = { keys, tick: seconds => now += seconds };
  state.leases = new DirectLeases(store, 'isolated', async (action, input) => {
    assert.equal(input.ProjectName, 'isolated');
    switch (action) {
      case 'CreateAPIKey':
        keys.push({ Name: input.Name, ID: next++, APIKey: 'token-' + input.Name });
        if (state.lost) throw Error('lost response');
        return {};
      case 'ListAPIKeys': return { APIKeys: keys };
      case 'GetApiKey':
        assert.deepEqual(input.ResourceIds, ['doubao-seed-2-0-mini-260428']);
        const expiry = now + input.DurationSeconds;
        return { ApiKey: state.fixed || 'temp' + ++ark, ExpiredTime: state.iso ? new Date(expiry * 1000).toISOString() : expiry };
      case 'DeleteAPIKey':
        if (state.fail) throw Error('offline');
        assert.ok(input.ID > 1);
        keys.splice(keys.findIndex(k => k.ID === input.ID), 1);
        return {};
      default: assert.fail();
    }
  });
  return state;
}

const start = 1800000000 - 28800;
const window = { slot: start };

test('1000 devices use four stable speech keys, independent Ark keys and no stored secrets', async t => {
  const { leases, keys } = fixture(t);
  const devices = Array.from({ length: 1000 }, (_, i) => String(i));
  const responses = await Promise.all(devices.map(id => leases.issue(id, window)));
  assert.equal(new Set(responses.map(r => r.seedKey)).size, 4);
  assert.equal(new Set(responses.map(r => r.arkKey)).size, 1000);
  assert.equal(keys.length, 5);
  assert.ok(responses.every(r => r.expiresAt <= start + 43200 && r.expiresAt > start + 43140));
  const restarted = new DirectLeases(leases.store, leases.project, leases.api);
  assert.equal((await restarted.issue('0', window)).seedKey, responses[0].seedKey);
  assert.ok((await restarted.issue('0')).expiresAt <= start + 900);
  assert.doesNotMatch(JSON.stringify(leases.store.db.prepare('SELECT * FROM direct_keys').all()), /token-|temp/);
});

test('prewarm five minutes early, switch at boundary, retire after five minutes', async t => {
  const { leases, tick, keys } = fixture(t);
  await leases.maintain();
  const a = await leases.issue('a', window);
  tick(42900);
  await leases.maintain();
  assert.equal(keys.length, 9);
  tick(299);
  assert.equal((await leases.issue('a', window)).seedKey, a.seedKey);
  tick(1);
  const b = await leases.issue('a', window);
  assert.notEqual(b.seedKey, a.seedKey);
  assert.equal(b.expiresAt, start + 86400);
  tick(299);
  await leases.maintain();
  assert.equal(keys.length, 9);
  tick(1);
  await leases.maintain();
  assert.equal(keys.length, 5);
  assert.ok(!keys.some(k => k.APIKey === a.seedKey));
});

test('failure at switch grants bounded grace, then fails closed', async t => {
  const state = fixture(t);
  const { leases, tick } = state;
  const a = await leases.issue('a', window);
  tick(43200);
  state.lost = true;
  const fallback = await leases.issue('a', {slot:start + 43200});
  assert.equal(fallback.seedKey, a.seedKey);
  assert.equal(fallback.expiresAt, start + 45000);
  tick(1800);
  await leases.sweep();
  assert.equal(state.keys.length, 1);
  await assert.rejects(leases.issue('a', {slot:start + 43200}));
});

test('lost creation and stuck deletion retain cleanup targets and block new keys', async t => {
  const state = fixture(t);
  state.lost = true;
  await assert.rejects(state.leases.issue('a'));
  state.tick(300);
  state.fail = true;
  await assert.rejects(state.leases.sweep());
  state.lost = false;
  await assert.rejects(state.leases.issue('b'));
  state.fail = false;
  await state.leases.sweep();
  assert.deepEqual(state.keys.map(k => k.ID), [1]);
});

test('manual rotation isolates one shard, rejects changed IDs, keeps unrelated rows', async t => {
  const { leases, keys, tick } = fixture(t);
  const a = await leases.issue('a', window);
  const versions = [0,0,0,0];
  versions[shardFor('a')]++;
  const rotated = new DirectLeases(leases.store, leases.project, leases.api, versions.join(','));
  assert.notEqual((await rotated.issue('a', window)).seedKey, a.seedKey);
  keys[1].ID = 99;
  tick(300);
  await assert.rejects(rotated.sweep());
  assert.equal(keys.length, 3);
});

test('invalid slots cannot create keys, old device rows drain on their recorded schedule', async t => {
  const { leases, tick, keys } = fixture(t);
  for (const input of [{slot:start+900},{slot:null},{slot:1},{...window,extra:true}])
    await assert.rejects(leases.issue('a', input), {status:400});
  keys.push({ Name:'old', ID:45, APIKey:'legacy' });
  leases.store.db.prepare('INSERT INTO direct_keys VALUES (?,?,?,?,?)').run('old','halfday:a','isolated',start+90,45);
  await leases.maintain();
  assert.equal(keys.length, 6);
  tick(90);
  await leases.sweep();
  assert.equal(keys.length, 5);
});

test('failed creation can retry and accept RFC3339 Ark expiry', async t => {
  const state = fixture(t);
  state.lost = true;
  await assert.rejects(state.leases.issue('a', window));
  state.lost = false;
  state.iso = true;
  assert.equal((await state.leases.issue('a', window)).expiresAt, start+43200);
  state.tick(120);
  await state.leases.sweep();
  assert.deepEqual(state.keys.map(k => k.ID), [1, 3]);
});

test('device quota applies across legacy and pooled requests without limiting peers', async t => {
  const { leases, tick } = fixture(t);
  for (let i = 0; i < 6; i++) await leases.issue('a', i%2 ? window : {});
  await assert.rejects(leases.issue('a', window), { status: 429 });
  await leases.issue('b', window);
  tick(60);
  await leases.issue('a', window);
});

test('provider duplicates cannot cross installations, even after restart', async t => {
  const state = fixture(t);
  state.fixed = 'synthetic-collision';
  const { leases, tick } = state;
  await leases.issue('a', window);
  const restarted = new DirectLeases(leases.store, leases.project, leases.api);
  await assert.rejects(restarted.issue('b', window), { status: 503 });
  const db = leases.store.db;
  assert.doesNotMatch(JSON.stringify(db.prepare('SELECT * FROM ark_owners').all()), /synthetic-collision/);
  state.fixed = null;
  await restarted.issue('b', window);
  tick(43201);
  await restarted.sweep();
  assert.equal(db.prepare('SELECT COUNT(*) AS n FROM ark_owners').get().n, 0);
});
