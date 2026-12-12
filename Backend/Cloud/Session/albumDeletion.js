import { httpError } from '../errors.js';
import { deletionAuthority, membershipETag, membershipGeneration } from './membership.js';

const uuid = /^[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12}$/i;
const uuid4 = /^[a-f0-9]{8}-[a-f0-9]{4}-4[a-f0-9]{3}-[89ab][a-f0-9]{3}-[a-f0-9]{12}$/i;
const etagPattern = /^"membership-(?:owner|[a-f0-9]{32}|[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12})"$/;
const invalid = () => httpError(400, 'INVALID_REQUEST', '删除请求格式无效');
const sevenDays = 7 * 86400000;

async function requireEmptyBody(body) {
    if (!body) return;
    const reader = body.getReader();
    try {
        for (;;) {
            const {done, value} = await reader.read();
            if (done) return;
            if (value.byteLength) {
                // Stop reading immediately. A cancellation failure cannot change the 400.
                void reader.cancel().catch(() => {});
                throw invalid();
            }
        }
    } finally {
        reader.releaseLock();
    }
}

export async function deleteFromAlbum(db, user, request, albumID, state, photoID = null, allowMutation = false) {
    const key = request.headers.get('Idempotency-Key');
    const condition = request.headers.get('If-Match');
    if (!uuid4.test(key) || !uuid.test(albumID) || (photoID !== null && !uuid.test(photoID)))
        throw invalid();
    await requireEmptyBody(request.body);

    const idempotencyKey = key.toLowerCase();
    const nonce = crypto.randomUUID();
    const now = Date.now();
    const fingerprint = JSON.stringify([user, request.method, new URL(request.url).pathname, condition]);
    if (!allowMutation) {
        const stored = await db.prepare('SELECT fingerprint,receipt FROM friend_album_delete_receipts WHERE key=? AND expires>?')
            .bind(idempotencyKey, now).first();
        if (!stored) throw httpError(404,'DELETION_DISABLED','删除功能暂不可用');
        if (stored.fingerprint !== fingerprint)
            throw httpError(409,'IDEMPOTENCY_KEY_REUSED','此操作标识已用于另一请求');
        return {receipt:JSON.parse(stored.receipt),recipients:[]};
    }
    const snapshotSQL = `SELECT a.owner,m.member,${membershipGeneration} AS generation,
        ${deletionAuthority} AS canDeletePhotos,COALESCE(l.revision,0) AS revision,
        EXISTS(SELECT 1 FROM friend_album_media WHERE album_id=a.id AND id=? AND state='ready') AS photoReady
        FROM friend_albums a LEFT JOIN friend_album_lifecycle l ON l.album_id=a.id
        LEFT JOIN friend_album_members m ON m.album_id=a.id AND m.member=?
        LEFT JOIN friend_album_applications p ON p.album_id=m.album_id AND p.member=m.member
        WHERE a.id=? AND COALESCE(l.dissolved,0)=0`;
    const guard = 'EXISTS(SELECT 1 FROM friend_album_delete_receipts WHERE key=? AND nonce=?)';
    const guarded = [idempotencyKey, nonce];
    const eligible =
        state === 'dissolved' ? 'member=owner' :
        state === 'deleted' ? 'canDeletePhotos AND photoReady' :
        `member<>owner AND ('"membership-' || generation || '"')=?`;
    const receipt = state === 'deleted'
        ? "json_object('albumID',?,'revision',revision+1,'state',?,'photoID',?)"
        : state === 'left'
            ? "json_object('albumID',?,'revision',revision+1,'state',?,'memberID',generation)"
            : "json_object('albumID',?,'revision',revision+1,'state',?)";
    const conditionValid = state === 'left' ? etagPattern.test(condition) : condition === null;
    // The nonce enables writes only when this transaction inserted the successful receipt.
    const result = await db.batch([
        db.prepare('DELETE FROM friend_album_delete_receipts WHERE key=? AND expires<=?').bind(idempotencyKey,now),
        db.prepare(snapshotSQL).bind(photoID,user,albumID),
        db.prepare(`INSERT OR IGNORE INTO friend_album_delete_receipts(key,fingerprint,nonce,receipt,expires)
            WITH snapshot AS (${snapshotSQL})
            SELECT ?,?,?,${receipt},? FROM snapshot WHERE ${eligible} AND ?`)
            .bind(photoID,user,albumID,idempotencyKey,fingerprint,nonce,albumID,state,
                ...(photoID === null ? [] : [photoID]),now+sevenDays,
                ...(state === 'left' ? [condition] : []),Number(conditionValid)),
        db.prepare(`SELECT member FROM friend_album_members WHERE album_id=? AND ${guard}`).bind(albumID,...guarded),
        db.prepare(`INSERT INTO friend_album_lifecycle(album_id,revision,dissolved)
            SELECT ?,1,? WHERE ${guard} ON CONFLICT(album_id)
            DO UPDATE SET revision=revision+1,dissolved=excluded.dissolved`).bind(albumID,Number(state === 'dissolved'),...guarded),
        ...(state === 'left' || state === 'dissolved' ? [
            db.prepare(`DELETE FROM friend_album_members WHERE album_id=? AND (? OR member=?) AND ${guard}`)
                .bind(albumID,Number(state === 'dissolved'),user,...guarded),
            db.prepare(`DELETE FROM friend_album_applications WHERE album_id=? AND (? OR member=?) AND ${guard}`)
                .bind(albumID,Number(state === 'dissolved'),user,...guarded),
        ] : []),
        ...(state === 'deleted' ? [
            db.prepare(`INSERT OR IGNORE INTO friend_album_deleted_media(album_id,item)
                SELECT ?,? WHERE ${guard}`).bind(albumID,photoID,...guarded),
        ] : []),
        ...(state === 'left' ? [
            db.prepare(`UPDATE friend_album_media SET state='deleting'
                WHERE album_id=? AND author=? AND state='pending' AND ${guard}`).bind(albumID,user,...guarded),
        ] : [
            db.prepare(`UPDATE friend_album_media SET state='deleting'
                WHERE album_id=? AND (? IS NULL OR id=?) AND state IN ('pending','ready') AND ${guard}`)
                .bind(albumID,photoID,photoID,...guarded),
        ]),
        db.prepare('SELECT fingerprint,receipt FROM friend_album_delete_receipts WHERE key=?').bind(idempotencyKey)
    ]);
    const stored = result.at(-1).results[0];
    if (stored) {
        if (stored.fingerprint !== fingerprint)
            throw httpError(409,'IDEMPOTENCY_KEY_REUSED','此操作标识已用于另一请求');
        return {receipt: JSON.parse(stored.receipt), recipients: result[3].results.map(row => row.member)};
    }
    if (state === 'left' && condition === null)
        throw httpError(428,'PRECONDITION_REQUIRED','请提供当前成员 ETag');
    if (!conditionValid) throw invalid();
    const current = result[1].results[0];
    if (!current) throw httpError(404,'ALBUM_NOT_FOUND','相册已不可用');
    if (state === 'left') {
        if (!current.member || condition !== membershipETag(current.generation))
            throw httpError(412,'MEMBERSHIP_CHANGED','成员资格已变更');
        throw httpError(403,'OWNER_REQUIRED','请先移交相册所有权');
    }
    if (state === 'dissolved' || !current.canDeletePhotos)
        throw httpError(403,'ROLE_REQUIRED','当前账号无权删除');
    throw httpError(404,'PHOTO_NOT_FOUND','照片已不可用');
}
