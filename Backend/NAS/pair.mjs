import { DatabaseSync } from 'node:sqlite';
import { join } from 'node:path';
import { newAdminPair, pairUpdate, showPair } from '../Connection/adminPair.mjs';

if ((process.env.AUTH_MODE ?? 'feedmebro') === 'device') throw new Error('请先配置账号认证并重启服务');
const pair = newAdminPair(process.env.PUBLIC_ORIGIN);
const db = new DatabaseSync(join(process.env.DATA_DIR || './data', 'albums.sqlite'));
try {
    db.exec('PRAGMA busy_timeout=5000');
    const result = db.prepare(pairUpdate).run(pair.hash, pair.expires);
    if (result.changes !== 1) throw new Error('服务已由账号认领');
} finally { db.close(); }
showPair(pair);
