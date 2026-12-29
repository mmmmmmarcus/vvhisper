import { Denied } from './security.js';

const resource = 'volc.seedasr.sauc.duration';
const beijing = 28800, staleAfter = 6 * 3600;
export const beijingDay = now => new Date((now + beijing) * 1000).toISOString().slice(0, 10);

// The provider has no spending cap for formal speech instances. Compare its own
// reported hours with ours. Reports lag, so this bounds spending, not exactly.
export class SpeechBudget {
  constructor(store, project, api, { day, month }) {
    const [dayHours, monthHours] = [Number(day), Number(month)];
    // An unset or malformed cap must never mean unlimited spending.
    if (![dayHours, monthHours].every(v => Number.isFinite(v) && v > 0)) throw new Denied(503);
    Object.assign(this, { store, project, api, dayHours, monthHours });
    store.db.exec('CREATE TABLE IF NOT EXISTS speech_budget(id INTEGER PRIMARY KEY, checked INTEGER, day REAL, month REAL, blocked INTEGER)');
    // The first run gets the same grace as an outage.
    store.db.prepare('INSERT OR IGNORE INTO speech_budget VALUES (1,?,0,0,0)').run(store.now());
  }
  state() { return this.store.db.prepare('SELECT * FROM speech_budget WHERE id=1').get(); }
  get blocked() {
    const { checked, blocked } = this.state();
    return blocked === 1 || this.store.now() - checked > staleAfter;
  }
  async check() {
    const now = this.store.now(), today = beijingDay(now);
    const result = await this.api('UsageMonitoring', { ProjectName: this.project, ResourceID: resource,
      Start: today.slice(0, 8) + '01', End: today, Mode: 'daily' });
    if (!Array.isArray(result.UsageMonitoring)) throw new Denied(503);
    let day = 0, month = 0;
    for (const { Day, Value, UsageType } of result.UsageMonitoring) {
      if (UsageType !== 'audio_duration') continue;
      if (typeof Value !== 'number' || !(Value >= 0)) throw new Denied(503);
      month += Value;
      if (Day === today) day += Value;
    }
    const blocked = day >= this.dayHours || month >= this.monthHours ? 1 : 0;
    this.store.db.prepare('UPDATE speech_budget SET checked=?,day=?,month=?,blocked=? WHERE id=1').run(now, day, month, blocked);
    return { day, month, blocked };
  }
}
