import { createHmac, randomUUID } from 'node:crypto';
import { httpError } from '../Cloud/errors.js';

const week = 7 * 86400000;
const uuidV4 = /^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;
const invalid = () => httpError(400, 'INVALID_REQUEST', '请检查请求参数');
export const albumMissing = () => httpError(404, 'ALBUM_NOT_FOUND', '相册不存在或不可用');
export const photoMissing = () => httpError(404, 'PHOTO_NOT_FOUND', '照片不存在或不可用');
export const membershipChanged = (status = 403) =>
    httpError(status, 'MEMBERSHIP_CHANGED', '成员资格已变更，请刷新相册');

export function migrateAlbumWrites(db) {
    db.exec(`
        CREATE TABLE IF NOT EXISTS nas_lifecycle (
            id TEXT PRIMARY KEY, version INTEGER NOT NULL DEFAULT 0, epoch INTEGER NOT NULL DEFAULT 0,
            until_ms INTEGER NOT NULL DEFAULT 0, app_final INTEGER NOT NULL DEFAULT 0
        );
        CREATE TABLE IF NOT EXISTS nas_album_revisions (album TEXT PRIMARY KEY, revision INTEGER NOT NULL);
        CREATE TABLE IF NOT EXISTS nas_write_receipts (
            subject TEXT NOT NULL, key TEXT NOT NULL, request TEXT NOT NULL, response TEXT NOT NULL,
            expires INTEGER NOT NULL, PRIMARY KEY(subject,key)
        );
        CREATE INDEX IF NOT EXISTS nas_write_expiry ON nas_write_receipts(expires);
        CREATE TABLE IF NOT EXISTS nas_photo_cleanup (album TEXT NOT NULL, photo TEXT NOT NULL, PRIMARY KEY(album,photo));
    `);
    if (!db.prepare('PRAGMA table_info(nas_lifecycle)').all().some(column => column.name === 'app_final'))
        db.exec('ALTER TABLE nas_lifecycle ADD COLUMN app_final INTEGER NOT NULL DEFAULT 0');
    // Trigger coverage includes existing joins, administrator removals and upload publication.
    for (const [name, event, table, row, condition] of [
        ['join', 'INSERT', 'members', 'NEW', '1'],
        ['leave', 'DELETE', 'members', 'OLD', '1'],
        ['manifest', 'UPDATE OF state', 'media', 'NEW', "(OLD.state='ready') <> (NEW.state='ready')"],
        ['access_changed', 'UPDATE OF access,assistant', 'members', 'NEW', 'OLD.access<>NEW.access OR OLD.assistant<>NEW.assistant']
    ]) {
        db.exec(`CREATE TRIGGER IF NOT EXISTS nas_revision_${name} AFTER ${event} ON friend_album_${table}
            WHEN ${condition} BEGIN
                INSERT INTO nas_album_revisions VALUES(${row}.album_id,1)
                ON CONFLICT(album) DO UPDATE SET revision=revision+1;
            END`);
    }
    db.exec(`CREATE TRIGGER IF NOT EXISTS nas_revision_owner AFTER UPDATE OF owner ON friend_albums
        WHEN OLD.owner<>NEW.owner BEGIN
            INSERT INTO nas_album_revisions VALUES(NEW.id,1) ON CONFLICT(album) DO UPDATE SET revision=revision+1;
        END`);
}

export function albumWrites(adapter, ops, transaction) {
    const db = adapter.sqlite;
    const revision = db.prepare('SELECT revision FROM nas_album_revisions WHERE album=?');
    const bump = db.prepare('INSERT INTO nas_album_revisions VALUES(?,1) ON CONFLICT(album) DO UPDATE SET revision=revision+1');
    const lookup = db.prepare(`SELECT a.owner, p.id AS memberID, m.assistant AS assistant
        FROM friend_album_members m JOIN friend_albums a ON a.id=m.album_id
        LEFT JOIN friend_album_applications p ON p.album_id=m.album_id AND p.member=m.member
        WHERE a.id=? AND m.member=?`);
    function currentRevision(album) { return revision.get(album)?.revision ?? 0; }
    function membership(album, actor) {
        const row = lookup.get(album, actor);
        if (!row) return null;
        const membershipETag = '"' + createHmac('sha256', adapter.transferKey)
            .update(JSON.stringify(['membership', album, actor, row.memberID])).digest('hex') + '"';
        return { memberID: row.memberID ?? actor, membershipETag,
            canDeletePhotos: row.owner === actor || !!row.assistant, owner: row.owner === actor };
    }
    function describe(album, actor) {
        const row = membership(album, actor);
        if (!row || !ops.active(album)) throw albumMissing();
        const { memberID, membershipETag, canDeletePhotos } = row;
        return { memberID, membershipETag, canDeletePhotos, revision: currentRevision(album) };
    }
    function write(actor, album, photo, action, path, req) {
        const key = req.headers['idempotency-key'];
        const ifMatch = req.headers['if-match'];
        if (!uuidV4.test(key ?? '') || req.headers['transfer-encoding'] || Number(req.headers['content-length']) > 0)
            throw invalid();
        const expires = Date.now() + week;
        const fingerprint = JSON.stringify([req.method, path, ifMatch ?? null]);
        return transaction(db, () => {
            const receipt = db.prepare('SELECT request,response FROM nas_write_receipts WHERE subject=? AND key=? AND expires>?')
                .get(actor, key.toLowerCase(), expires - week);
            if (receipt) {
                if (receipt.request !== fingerprint)
                    throw httpError(409, 'IDEMPOTENCY_KEY_REUSED', '请求标识已用于其他操作');
                return JSON.parse(receipt.response);
            }
            if (action === 'left') {
                if (ifMatch === undefined)
                    throw httpError(428, 'PRECONDITION_REQUIRED', '请提供当前成员资格的 If-Match');
                if (!/^"[\x21\x23-\x7e\x80-\xff]*"$/.test(ifMatch)) throw invalid();
            } else if (ifMatch !== undefined) throw invalid();

            if (!ops.active(album) || !db.prepare('SELECT 1 FROM friend_albums WHERE id=?').get(album)) throw albumMissing();
            const member = membership(album, actor);
            if (action === 'left' && member?.membershipETag !== ifMatch) throw membershipChanged(412);
            if (!member) throw albumMissing();
            const result = { albumID: album, revision: 0, state: action };
            if (action === 'dissolved') {
                if (!member.owner) throw httpError(403, 'OWNER_REQUIRED', '只有相册所有者可以解散相册');
                db.prepare(`INSERT INTO nas_lifecycle(id,version,until_ms,app_final) VALUES(?,1,?,1)
                    ON CONFLICT(id) DO UPDATE SET version=version+1,until_ms=excluded.until_ms,app_final=1`)
                    .run(album, Date.now());
                db.prepare('UPDATE friend_albums SET invitation=? WHERE id=?').run(randomUUID(), album);
                db.prepare("DELETE FROM friend_album_applications WHERE album_id=? AND status='pending'").run(album);
                db.prepare('DELETE FROM friend_album_handoffs WHERE album_id=?').run(album);
                bump.run(album);
                ops.audit('app-owner', album, 'app-dissolve');
            } else if (action === 'deleted') {
                if (!member.canDeletePhotos)
                    throw httpError(403, 'PHOTO_DELETE_FORBIDDEN', '当前成员无权删除照片');
                const deleted = db.prepare("UPDATE friend_album_media SET state='deleted',bytes=0,manifest='{}',author='' WHERE album_id=? AND id=? AND state='ready'")
                    .run(album, photo);
                if (!deleted.changes) throw photoMissing();
                db.prepare('INSERT INTO nas_photo_cleanup VALUES(?,?)').run(album, photo);
                result.photoID = photo;
            } else {
                if (member.owner) throw httpError(409, 'OWNER_CANNOT_LEAVE', '相册所有者不能退出相册');
                db.prepare("UPDATE friend_album_applications SET status='removed',invitation='' WHERE album_id=? AND member=?")
                    .run(album, actor);
                db.prepare('DELETE FROM friend_album_members WHERE album_id=? AND member=?').run(album, actor);
                result.memberID = member.memberID;
            }
            result.revision = currentRevision(album);
            db.prepare(`INSERT INTO nas_write_receipts VALUES(?,?,?,?,?) ON CONFLICT(subject,key)
                DO UPDATE SET request=excluded.request,response=excluded.response,expires=excluded.expires`)
                .run(actor, key.toLowerCase(), fingerprint, JSON.stringify(result), expires);
            return result;
        });
    }
    return { write, describe, currentRevision,
        prune: () => db.prepare('DELETE FROM nas_write_receipts WHERE expires<=?').run(Date.now()) };
}
