import { DatabaseSync } from 'node:sqlite';
import { SessionStore } from './security.js';

export class Store extends SessionStore {
  constructor(path, key, now) {
    const db = new DatabaseSync(path);
    db.exec('PRAGMA journal_mode=WAL; PRAGMA busy_timeout=5000;');
    super(db, key, now);
  }
}
