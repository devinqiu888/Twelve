import { httpError } from '../errors.js';

export const validID = id => typeof id === 'string' && /^[a-f0-9]{64}$/.test(id);
const invalid = () => httpError(400,'INVALID_ENCRYPTION','加密参数无效');
export async function policy(db, album) {
    return { version:1, keyID:(await db.prepare('SELECT key_id FROM friend_album_encryption WHERE album_id=?').bind(album).first())?.key_id ?? null };
}
export async function enable(db, album, member, keyID) {
    if (!validID(keyID)) throw invalid();
    if (album.owner !== member) throw httpError(403,'OWNER_REQUIRED','只有相册所有者可以开启加密');
    await db.batch([
        db.prepare(`INSERT OR IGNORE INTO friend_album_legacy_media(album_id,item,manifest)
            SELECT m.album_id,m.id,m.manifest FROM friend_album_media m JOIN friend_albums a ON a.id=m.album_id
            WHERE m.album_id=? AND a.owner=? AND m.state='ready'
            AND NOT EXISTS (SELECT 1 FROM friend_album_encryption WHERE album_id=m.album_id)
            AND NOT EXISTS (SELECT 1 FROM friend_album_media WHERE album_id=m.album_id AND state='pending')`)
            .bind(album.id,member),
        db.prepare(`INSERT OR IGNORE INTO friend_album_encryption
            SELECT id,? FROM friend_albums WHERE id=? AND owner=? AND NOT EXISTS
            (SELECT 1 FROM friend_album_media WHERE album_id=? AND state='pending')`).bind(keyID,album.id,member,album.id),
    ]);
    const current = await policy(db,album.id);
    if (current.keyID !== keyID) throw httpError(409,'ENABLE_CONFLICT','相册已使用其他密钥，或仍有未完成的上传');
    return current;
}
// Both ticket issuance and object delivery must classify the same immutable manifest.
export function readableManifest(row) {
    const parts = JSON.parse(row.manifest);
    const expected = row.albumKeyID;
    const ids = Object.values(parts).map(part => part?.keyID ?? null);
    if (!parts.original || !ids.length || !(ids.every(id => id === expected)
        || (expected && row.legacyAtActivation && ids.every(id => id === null)))) {
        throw httpError(403,'MEDIA_PROTECTION_MISMATCH','媒体加密状态无法确认，已停止读取');
    }
    return parts;
}
export async function requestDevice(db, album, member, pub) {
    if (typeof pub !== 'string' || !/^[A-Za-z0-9+/]{43}=$/.test(pub)) throw invalid();
    const expires = Date.now()+300000;
    const result = await db.prepare(`INSERT INTO friend_album_key_requests(album_id,member,public_key,expires)
        SELECT e.album_id,m.member,?,? FROM friend_album_encryption e JOIN friend_album_members m ON m.album_id=e.album_id
        WHERE e.album_id=? AND m.member=? ON CONFLICT(album_id,member) DO UPDATE SET public_key=excluded.public_key,expires=excluded.expires,envelope=NULL`)
        .bind(pub,expires,album.id,member).run();
    if (!result.meta.changes) throw invalid();
    return { expires };
}
export async function approveDevice(db, album, member, { publicKey, envelope }) {
    if (typeof envelope !== 'string' || !/^[A-Za-z0-9+/]{107}=$/.test(envelope) || typeof publicKey !== 'string') throw invalid();
    const result = await db.prepare(`UPDATE friend_album_key_requests SET envelope=?
        WHERE album_id=? AND public_key=? AND expires>? AND envelope IS NULL
        AND EXISTS (SELECT 1 FROM friend_album_members m WHERE m.album_id=? AND m.member=friend_album_key_requests.member)
        AND EXISTS (SELECT 1 FROM friend_albums a WHERE a.id=? AND a.owner=?)`)
        .bind(envelope,album.id,publicKey,Date.now(),album.id,album.id,member).run();
    if (!result.meta.changes) throw httpError(403,'GRANT_DENIED','需要相册所有者授权，且设备码必须有效');
    return {};
}
export async function myEnvelope(db, album, member) {
    return { envelope:(await db.prepare('SELECT envelope FROM friend_album_key_requests WHERE album_id=? AND member=? AND expires>?')
        .bind(album.id,member,Date.now()).first())?.envelope ?? null };
}
