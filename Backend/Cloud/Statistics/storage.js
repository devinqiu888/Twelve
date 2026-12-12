import { activityWindow } from './activity.js';

const pageSize = 40;
const leaseMs = 10 * 60 * 1000;
const refreshMs = 25 * 60 * 1000;
const uuid = '[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12}';
const objectKey = new RegExp(`^(${uuid})/(${uuid})/([^/]+)$`, 'i');
const guard = 'EXISTS(SELECT 1 FROM official_storage_job WHERE id=1 AND lease=?)';

async function seedAlbums(db, job) {
    const { results } = await db.prepare(`SELECT a.id,a.title,
        CASE WHEN l.dissolved=1 THEN 'dissolved' WHEN x.mode='paused' THEN 'paused' ELSE 'active' END AS state
        FROM friend_albums a LEFT JOIN friend_album_lifecycle l ON l.album_id=a.id
        LEFT JOIN friend_album_settings x ON x.album_id=a.id WHERE a.id>? ORDER BY a.id LIMIT ?`)
        .bind(job.cursor, pageSize).all();
    const statements = results.map(({id,title,state}) => db.prepare(`INSERT OR IGNORE INTO official_storage_albums
        SELECT ?,?,?,? WHERE ${guard}`).bind(job.generation,id,title,state,job.lease));
    const more = results.length === pageSize;
    return { statements, phase: more ? 'albums' : 'expect', cursor: more ? results.at(-1).id : '' };
}

async function captureReady(db, job, prefix) {
    const [album,item] = job.cursor ? JSON.parse(job.cursor) : ['',''];
    const { results } = await db.prepare(`SELECT album_id,id,manifest FROM friend_album_media
        WHERE state='ready' AND (album_id,id)>(?,?) ORDER BY album_id,id LIMIT ?`)
        .bind(album,item,pageSize).all();
    const statements = results.map(row => db.prepare(`INSERT OR IGNORE INTO official_storage_expected
        SELECT ?,? || part.key,?,?,part.key,json_extract(part.value,'$.size')
        FROM json_each(CASE WHEN json_valid(?) THEN ? ELSE '{}' END) part
        WHERE part.key IN ('original','paired','thumbnail') AND part.type='object'
            AND CASE WHEN part.type='object' THEN json_type(part.value,'$.size')='integer'
                AND json_extract(part.value,'$.size')>0 ELSE 0 END
            AND EXISTS(SELECT 1 FROM official_storage_albums WHERE generation=? AND album=?) AND ${guard}`)
        .bind(job.generation,`${prefix}${row.album_id}/${row.id}/`,row.album_id,row.id,row.manifest,row.manifest,
            job.generation,row.album_id,job.lease));
    const more = results.length === pageSize;
    if (!more) statements.push(db.prepare(`INSERT INTO official_storage_checks
        SELECT ?,'*','ready_baseline',0,0 WHERE ${guard}`).bind(job.generation,job.lease));
    const last = results.at(-1);
    return { statements, phase: more ? 'expect' : 'scan',
        cursor: more ? JSON.stringify([last.album_id,last.id]) : '' };
}

async function scanObjects(db, bucket, job, prefix) {
    const page = await bucket.list({prefix, limit:pageSize, cursor:job.cursor || undefined});
    if (page.truncated && (!page.cursor || page.cursor === job.cursor)) throw new Error('Invalid R2 cursor');
    const statements = page.objects.map(object => {
        const [, album = '', item = '', component = ''] = objectKey.exec(object.key.slice(prefix.length)) ?? [];
        const componentPath = ['original','paired','thumbnail'].includes(component) ? '$.' + component : null;
        return db.prepare(`INSERT INTO official_storage_objects
            SELECT ?,?,COALESCE(a.album,''),CASE
                WHEN json_type(CASE WHEN json_valid(m.manifest) THEN m.manifest ELSE '{}' END,?) IS NOT 'object' THEN 'unknown'
                WHEN m.state='pending' AND m.created<=? THEN 'deleting'
                WHEN m.state='pending' THEN 'pending'
                WHEN m.state='deleting' THEN 'deleting'
                WHEN m.state='ready' THEN CASE WHEN ?='thumbnail' THEN 'derived' ELSE 'original' END
                ELSE 'unknown' END,?
            FROM (SELECT 1)
            LEFT JOIN official_storage_albums a ON a.generation=? AND a.album=?
            LEFT JOIN friend_album_media m ON m.album_id=a.album AND m.id=?
            WHERE ${guard}
            ON CONFLICT(generation,key) DO UPDATE SET album=excluded.album,category=excluded.category,bytes=excluded.bytes`)
            .bind(job.generation,object.key,componentPath,job.started-86400000,component,object.size,job.generation,album,item,job.lease);
    });
    return { statements, phase: page.truncated ? 'scan' : 'sum', cursor: page.truncated ? page.cursor : '' };
}

async function sumObjects(db, job) {
    const { results } = await db.prepare(`SELECT key,album,category,bytes FROM official_storage_objects
        WHERE generation=? AND key>? ORDER BY key LIMIT ?`).bind(job.generation,job.cursor,pageSize).all();
    return tallyPage(db,job,results,'reconcile');
}

async function reconcileReady(db, job) {
    const { results } = await db.prepare(`WITH page AS (
        SELECT * FROM official_storage_expected WHERE generation=? AND key>? ORDER BY key LIMIT ?
    )
    SELECT e.key,e.album,
        CASE WHEN m.id IS NULL OR json_extract(CASE WHEN json_valid(m.manifest) THEN m.manifest ELSE '{}' END,
            '$.' || e.component || '.size') IS NOT e.bytes THEN NULL
            WHEN o.key IS NULL THEN 'ready_missing'
            WHEN o.bytes<>e.bytes THEN 'ready_size_mismatch' END AS category,
        CASE WHEN o.key IS NULL THEN e.bytes ELSE abs(o.bytes-e.bytes) END AS bytes
    FROM page e LEFT JOIN friend_album_media m ON m.album_id=e.album AND m.id=e.item AND m.state='ready'
    LEFT JOIN official_storage_objects o ON o.generation=e.generation AND o.key=e.key ORDER BY e.key`)
        .bind(job.generation,job.cursor,pageSize).all();
    return tallyPage(db,job,results,'idle','official_storage_checks');
}

function tallyPage(db, job, results, nextPhase, table = 'official_storage_totals') {
    const totals = new Map();
    for (const {album,category,bytes} of results) {
        if (!category) continue;
        for (const scope of [album,'*']) {
            const key = JSON.stringify([scope,category]);
            const total = totals.get(key) ?? {scope,category,objects:0,bytes:0};
            total.objects++;
            total.bytes += bytes;
            totals.set(key,total);
        }
    }
    const statements = [...totals.values()].map(({scope,category,objects,bytes}) =>
        db.prepare(`INSERT INTO ${table} SELECT ?,?,?,?,? WHERE ${guard}
            ON CONFLICT(generation,album,category) DO UPDATE SET
            objects=objects+excluded.objects,bytes=bytes+excluded.bytes`)
            .bind(job.generation,scope,category,objects,bytes,job.lease));
    const more = results.length === pageSize;
    return { statements, phase: more ? job.phase : nextPhase, cursor: more ? results.at(-1).key : '' };
}

export async function refreshOfficialStorage(env, now = Date.now(), pages = 12, objectPrefix = 'twelve/v1') {
    const prefix = objectPrefix + '/';
    const db = env.CLOUDSTORAGE_DB;
    const lease = crypto.randomUUID();
    const job = await db.prepare(`UPDATE official_storage_job SET lease=?,lease_until=?,
        generation=generation+(phase='idle'),started=CASE WHEN phase='idle' THEN ? ELSE started END,
        phase=CASE WHEN phase='idle' THEN 'albums' ELSE phase END
        WHERE id=1 AND lease_until<=? AND (phase<>'idle' OR published_finished IS NULL OR published_finished<=?)
        RETURNING generation,phase,cursor,lease,started`).bind(lease,now+leaseMs,now,now,now-refreshMs).first();
    if (!job) return;
    try {
        for (let index = 0; index < pages && job.phase !== 'idle'; index++) {
            let step;
            if (job.phase === 'albums') step = await seedAlbums(db,job);
            else if (job.phase === 'expect') step = await captureReady(db,job,prefix);
            else if (job.phase === 'scan') step = await scanObjects(db,env.CLOUDSTORAGE_BUCKET,job,prefix);
            else if (job.phase === 'sum') step = await sumObjects(db,job);
            else step = await reconcileReady(db,job);
            const finished = step.phase === 'idle';
            const progress = finished
                ? db.prepare(`UPDATE official_storage_job SET phase='idle',cursor='',published=generation,
                    published_started=started,published_finished=?,lease=NULL,lease_until=0,failed=NULL
                    WHERE id=1 AND lease=?`).bind(Date.now(),lease)
                : db.prepare('UPDATE official_storage_job SET phase=?,cursor=? WHERE id=1 AND lease=?')
                    .bind(step.phase,step.cursor,lease);
            const result = await db.batch([...step.statements,progress]);
            if (!result.at(-1).meta.changes) return;
            job.phase = step.phase;
            job.cursor = step.cursor;
        }
    } catch (error) {
        await db.prepare('UPDATE official_storage_job SET failed=? WHERE id=1 AND lease=?').bind(Date.now(),lease).run();
        throw error;
    } finally {
        await db.prepare('UPDATE official_storage_job SET lease=NULL,lease_until=0 WHERE id=1 AND lease=?').bind(lease).run();
    }
}

export async function pruneOfficialStatistics(db) {
    const old = table => db.prepare(`DELETE FROM ${table} WHERE rowid IN (SELECT rowid FROM ${table}
        WHERE generation<(SELECT published FROM official_storage_job WHERE id=1) LIMIT 500)`);
    await db.batch([
        old('official_storage_albums'), old('official_storage_objects'), old('official_storage_totals'), old('official_storage_expected'),
        old('official_storage_checks'),
        db.prepare('DELETE FROM official_activity WHERE member IN (SELECT member FROM official_activity WHERE last_seen<=? LIMIT 500)')
            .bind(Date.now()-activityWindow),
    ]);
}
