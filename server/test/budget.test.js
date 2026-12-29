import test from 'node:test';
import assert from 'node:assert/strict';
import { DirectLeases } from '../src/direct.js';
import { SpeechBudget, beijingDay } from '../src/budget.js';
import { Store } from '../src/store.js';

const start = Date.parse('2026-12-29T00:00:00Z') / 1000; // 08:00 in Beijing
function fixture(t) {
  let now = start, next = 1;
  const store = new Store(':memory:', 'x'.repeat(32), () => now);
  t.after(() => store.close());
  const state = { store, keys: [], usage: [], queries: [], tick: s => now += s, now: () => now };
  const api = async (action, input) => {
    assert.equal(input.ProjectName, 'isolated');
    switch (action) {
      case 'UsageMonitoring':
        if (state.offline) throw Error('offline');
        state.queries.push(input);
        return { UsageMonitoring: state.usage };
      case 'CreateAPIKey': state.keys.push({ Name: input.Name, ID: next++, APIKey: 'k-' + input.Name }); return {};
      case 'ListAPIKeys': return { APIKeys: state.keys };
      case 'GetApiKey': return { ApiKey: 'ark' + next++, ExpiredTime: now + input.DurationSeconds };
      case 'DeleteAPIKey':
        if (state.stuck) throw Error('stuck');
        state.keys.splice(state.keys.findIndex(k => k.ID === input.ID), 1); return {};
      default: assert.fail(action);
    }
  };
  state.budget = new SpeechBudget(store, 'isolated', api, { day: '2', month: '50' });
  state.leases = new DirectLeases(store, 'isolated', api, undefined, state.budget);
  state.use = (Day, Value) => state.usage.push({ Day, Value, UsageType: 'audio_duration' });
  return state;
}

test('daily cap deletes all keys, answers 429 and recovers next Beijing day', async t => {
  const s = fixture(t);
  s.use('2026-12-29', 1.99);
  await s.leases.maintain();
  const before = await s.leases.issue('a');
  assert.equal(s.keys.length, 4);
  assert.deepEqual([s.queries[0].Start, s.queries[0].End], ['2026-12-01', '2026-12-29']);
  s.usage[0].Value = 2;
  s.tick(60); await s.leases.maintain();
  assert.equal(s.keys.length, 0);
  await assert.rejects(s.leases.issue('a'), { status: 429 });
  s.tick(60); await s.leases.maintain();
  assert.equal(s.keys.length, 0);
  s.tick(16 * 3600);
  assert.equal(beijingDay(s.now()), '2026-12-30');
  await s.leases.maintain();
  assert.equal(s.keys.length, 4);
  assert.notEqual((await s.leases.issue('a')).seedKey, before.seedKey);
});

test('monthly cap holds across days and clears in a new month', async t => {
  const s = fixture(t);
  for (let d = 1; d <= 28; d++) s.use('2026-12-' + String(d).padStart(2, '0'), 1.8);
  await s.leases.maintain();
  await assert.rejects(s.leases.issue('a'), { status: 429 });
  s.tick(86400); await s.leases.maintain();
  await assert.rejects(s.leases.issue('a'), { status: 429 });
  s.usage = []; s.tick(2 * 86400); await s.leases.maintain();
  assert.equal(s.queries.at(-1).Start, '2027-01-01');
  await s.leases.issue('a');
});

test('brief report outages keep service, six hours without a report stops it', async t => {
  const s = fixture(t);
  await s.leases.maintain();
  s.offline = true;
  s.tick(3600); await assert.rejects(s.leases.maintain());
  await s.leases.issue('a');
  s.tick(5 * 3600 + 1); await s.leases.maintain();
  assert.equal(s.keys.length, 0);
  await assert.rejects(s.leases.issue('a'), { status: 429 });
  s.offline = false; await s.leases.maintain();
  await s.leases.issue('a');
});

test('an outage cannot lift a cap, and failed deletions are retried', async t => {
  const s = fixture(t);
  await s.leases.maintain();
  s.use('2026-12-29', 9); s.stuck = true;
  s.tick(60); await assert.rejects(s.leases.maintain());
  assert.equal(s.keys.length, 4);
  await assert.rejects(s.leases.issue('a'), { status: 429 });
  s.stuck = false; s.offline = true;
  s.tick(60); await s.leases.maintain();
  assert.equal(s.keys.length, 0);
  await assert.rejects(s.leases.issue('a'), { status: 429 });
});

test('malformed reports are not zero usage, and caps are mandatory', async t => {
  const s = fixture(t);
  s.usage = null; await assert.rejects(s.budget.check());
  s.usage = [{ Day: '2026-12-29', Value: '3', UsageType: 'audio_duration' }]; await assert.rejects(s.budget.check());
  for (const day of [undefined, '', '0', 'x']) assert.throws(() => new SpeechBudget(s.store, 'isolated', null, { day, month: '50' }));
});
