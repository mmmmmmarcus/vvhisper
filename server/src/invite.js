import { Store } from './store.js';
if (!process.stdout.isTTY) throw Error('Run interactively. Never log enrollment codes.');
process.umask(0o077);
const store = new Store(process.env.DATABASE_PATH ?? './service.sqlite', process.env.SESSION_SECRET);
try { console.log(store.invite()); } finally { store.close(); }
