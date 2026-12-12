import { httpError } from './errors.js';

const defaults = {albumLimit: 4, memberLimit: 2};
const leaseMs = 30000;
const refreshMs = 8000;

export async function downloadSettings(db, album, member, edit) {
    if (album.owner !== member) throw httpError(403, 'OWNER_REQUIRED', '只有相册所有者可以管理下载限制');
    if (edit !== undefined) {
        const albumLimit = edit?.albumLimit, memberLimit = edit?.memberLimit;
        if (!Number.isInteger(albumLimit) || albumLimit < 1 || albumLimit > 128 ||
            !Number.isInteger(memberLimit) || memberLimit < 1 || memberLimit > albumLimit)
            throw httpError(400, 'INVALID_LIMIT', '相册上限为 1–128，每人上限不得超过相册上限');
        const result = await db.prepare(`INSERT INTO friend_album_settings(album_id,album_limit,member_limit)
            SELECT id,?,? FROM friend_albums WHERE id=? AND owner=?
            ON CONFLICT(album_id) DO UPDATE SET album_limit=excluded.album_limit,
            member_limit=excluded.member_limit`).bind(albumLimit, memberLimit, album.id, member).run();
        if (!result.meta.changes) throw httpError(403, 'OWNER_REQUIRED', '相册所有者已变更');
    }
    const [settings, usage] = await db.batch([
        db.prepare('SELECT album_limit AS albumLimit,member_limit AS memberLimit FROM friend_album_settings WHERE album_id=?').bind(album.id),
        db.prepare(`SELECT COUNT(*) AS activeItems,COUNT(DISTINCT member) AS activeMembers FROM
            (SELECT member,item FROM friend_album_download_streams WHERE album_id=? AND expires>?
            GROUP BY member,item)`).bind(album.id, Date.now()),
    ]);
    return { ...(settings.results[0] ?? defaults), ...usage.results[0] };
}

// One row tracks a component response. Both live-photo components share the same (member,item) slot.
export async function acquireDownload(db, album, member, item, component) {
    if (component === 'thumbnail') return null;
    const now = Date.now();
    const id = crypto.randomUUID();
    const [, admission] = await db.batch([
        db.prepare('DELETE FROM friend_album_download_streams WHERE expires<=?').bind(now),
        db.prepare(`WITH active AS (
            SELECT member,item FROM friend_album_download_streams WHERE album_id=? GROUP BY member,item
        ), limits AS (
            SELECT COALESCE(MAX(album_limit),?) AS total,COALESCE(MAX(member_limit),?) AS personal
            FROM friend_album_settings WHERE album_id=?
        )
        INSERT OR IGNORE INTO friend_album_download_streams(lease,album_id,member,item,component,expires)
        SELECT ?,?,?,?,?,? FROM limits
        WHERE EXISTS (SELECT 1 FROM active WHERE member=? AND item=?)
        OR ((SELECT COUNT(*) FROM active)<limits.total AND (SELECT COUNT(*) FROM active WHERE member=?)<limits.personal)`)
            .bind(album, defaults.albumLimit, defaults.memberLimit, album, id, album, member, item, component, now + leaseMs, member, item, member),
    ]);
    if (!admission.meta.changes) {
        const error = httpError(429, 'DOWNLOAD_BUSY', '正在等待相册原件下载名额');
        error.retryAfter = 2;
        throw error;
    }
    let nextCheck = now + refreshMs;
    return {
        async heartbeat() {
            const time = Date.now();
            if (time < nextCheck) return;
            const renewed = await db.prepare('UPDATE friend_album_download_streams SET expires=? WHERE lease=? AND expires>?')
                .bind(time + leaseMs, id, time).run();
            if (!renewed.meta.changes) throw httpError(409, 'DOWNLOAD_EXPIRED', '原件传输已超时，请重新下载');
            nextCheck = time + refreshMs;
        },
        async release() {
            await db.prepare('DELETE FROM friend_album_download_streams WHERE lease=?').bind(id).run();
        }
    };
}
