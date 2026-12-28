import test from 'node:test';
import assert from 'node:assert/strict';
import { DirectLeases } from '../src/direct.js';
import { Store } from '../src/store.js';

function fixture(t) {
  let now = 1800000000;
  const store = new Store(':memory:', 'x'.repeat(32), () => now);
  t.after(() => store.close());
  const keys = [{ Name: 'unrelated', ID: 1, APIKey: 'other' }];
  let next = 2;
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
        return { ApiKey: 'temp', ExpiredTime: state.iso ? new Date(expiry * 1000).toISOString() : expiry };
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
test('same-device requests coalesce and reuse, rotation does not revoke an active hold', async t => {
  const { leases, tick, keys } = fixture(t);
  const [a, b] = await Promise.all([leases.issue('a'), leases.issue('a')]);
  assert.deepEqual(a,b);
  assert.equal(keys.length, 2);
  tick(10);
  assert.deepEqual(await leases.issue('a'), a);
  assert.notEqual((await leases.issue('b')).seedKey, a.seedKey);
  tick(750);
  const fresh = await leases.issue('a');
  assert.notEqual(fresh.seedKey, a.seedKey);
  tick(140);
  await leases.sweep();
  assert.deepEqual(keys.map(k => k.ID), [1,3,4]);
});
test('lost creation and failed deletion are swept on retry, stuck cleanup blocks issuance', async t => {
  const state = fixture(t);
  state.lost = true;
  await assert.rejects(state.leases.issue('a'));
  state.tick(1100);
  state.fail = true;
  await assert.rejects(state.leases.sweep());
  state.lost = false;
  await assert.rejects(state.leases.issue('b'));
  state.fail = false;
  await state.leases.sweep();
  assert.deepEqual(state.keys.map(k => k.ID), [1]);
});
test('never delete a replacement key with a different ID', async t => {
  const { leases, tick, keys } = fixture(t);
  await leases.issue('a');
  keys[1].ID = 99;
  tick(900);
  await assert.rejects(leases.sweep());
  assert.equal(keys.length, 2);
});
test('12h keys rotate at the next local slot, preserve active holds and isolate legacy requests', async t => {
  const { leases, tick, keys } = fixture(t);
  const start = 1800000000;
  const slot = start - 3600;
  const a = await leases.issue('a', { slot });
  assert.equal(a.expiresAt, start + 43200);
  assert.equal((await leases.issue('a')).expiresAt, start + 900);
  tick(900);
  await leases.sweep();
  assert.deepEqual(await leases.issue('a', { slot }), a);
  tick(38700);
  const next = { slot: slot + 43200 };
  const b = await leases.issue('a', next);
  assert.notEqual(b.seedKey, a.seedKey);
  assert.equal(b.expiresAt, start + 39600 + 43200);
  assert.deepEqual(await leases.issue('a', next), b);
  assert.equal(keys.length, 3);
  tick(3600);
  await leases.sweep();
  assert.deepEqual(keys.map(k => k.ID), [1, 4]);
  for (const input of [{slot: start + 50000}, {slot: 1}, {slot: null}, {slot, extra: true}])
    await assert.rejects(leases.issue('a', input), {status: 400});
});

test('failed creation does not block the next hold for a half day', async t => {
  const state = fixture(t);
  const slot = 1800000000;
  state.lost = true;
  await assert.rejects(state.leases.issue('a', {slot}));
  state.lost = false;
  state.iso = true;
  const lease = await state.leases.issue('a', {slot});
  assert.equal(lease.expiresAt, slot + 43200);
  state.tick(120);
  await state.leases.sweep();
  assert.deepEqual(state.keys.map(key => key.ID), [1, 3]);
});
