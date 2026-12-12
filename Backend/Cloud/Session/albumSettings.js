import { httpError } from '../errors.js';

const forbidden = () => httpError(403, 'OWNER_REQUIRED', '只有相册所有者可以修改此设置');
export const effectiveQuota = 'COALESCE(l.quota_mib,l.limit_mib,5120)';

export async function storageSettings(db, album, user) {
    if (album.owner !== user) throw forbidden();
    const limits = await db.prepare(`SELECT ${effectiveQuota} AS quotaMiB, COALESCE(l.limit_mib,5120) AS ceilingMiB,
        COALESCE(l.photo_mib,100) AS photoMiB, COALESCE(l.video_mib,1024) AS videoMiB, COALESCE(l.live_mib,1124) AS liveMiB
        FROM friend_albums a LEFT JOIN friend_album_settings l ON l.album_id=a.id WHERE a.id=? AND a.owner=?`).bind(album.id,user).first();
    if (!limits) throw forbidden();
    const usage = await db.prepare(`SELECT COALESCE(SUM(CASE WHEN state='ready' THEN bytes ELSE 0 END),0) AS storedBytes,
        COALESCE(SUM(CASE WHEN state<>'ready' THEN bytes ELSE 0 END),0) AS reservedBytes
        FROM friend_album_media WHERE album_id=?`).bind(album.id).first();
    return { ...limits,...usage };
}

export async function setStorage(db, album, user, limits) {
    if (album.owner !== user) throw forbidden();
    const { quotaMiB,photoMiB,videoMiB,liveMiB } = limits;
    for (const [value,max] of [[quotaMiB,1048576],[photoMiB,100],[videoMiB,1024],[liveMiB,1124]]) {
        if (!Number.isSafeInteger(value) || value < 1 || value > max)
            throw httpError(400,'INVALID_LIMIT','大小须为范围内的整数 MiB');
    }
    const saved = await db.prepare(`INSERT INTO friend_album_settings(album_id,quota_mib,photo_mib,video_mib,live_mib)
        SELECT a.id,?,?,?,? FROM friend_albums a LEFT JOIN friend_album_settings l ON l.album_id=a.id
        WHERE a.id=? AND a.owner=? AND ?<=COALESCE(l.limit_mib,5120)
        ON CONFLICT(album_id) DO UPDATE SET quota_mib=excluded.quota_mib,photo_mib=excluded.photo_mib,
        video_mib=excluded.video_mib,live_mib=excluded.live_mib`).bind(quotaMiB,photoMiB,videoMiB,liveMiB,album.id,user,quotaMiB).run();
    if (!saved.meta.changes) throw httpError(409,'ALBUM_CEILING','设置未生效，请检查相册的服务配额及管理权限');
    return storageSettings(db,album,user);
}

export async function requireMediaAccess(db, album, user, access) {
    const row = await db.prepare(`SELECT CASE WHEN a.owner=m.member THEN 'contribute' ELSE m.access END AS access
        FROM friend_album_members m JOIN friend_albums a ON a.id=m.album_id WHERE m.album_id=? AND m.member=?`)
        .bind(album,user).first();
    if (!row || (access==='upload' && row.access!=='contribute') || (access==='original' && row.access==='view'))
        throw httpError(403,'MEDIA_PERMISSION','当前相册权限不允许此操作');
}
