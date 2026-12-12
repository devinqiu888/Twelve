import { readableManifest } from '../Session/albumEncryption.js';
import { acquireDownload } from '../downloadLimits.js';
import { limitBody } from './downloadBody.js';
import { advanceAlbumRevision, mediaSnapshot, mediaSnapshotSQL } from '../Session/membership.js';
import {
    createMultipartUpload,
    resumeMultipartUpload,
    requireBucket,
    getObjectForResponse,
    parseRangeHeader,
    objectResponse,
} from './storage/index.js';
import { httpError } from '../errors.js';

const partSize = 8 * 1024 * 1024;
function keyFor(env, row, name) {
    const prefix = env.FRIEND_ALBUM_OBJECT_PREFIX ?? 'friend-albums';
    if (!['friend-albums', 'twelve/v1'].includes(prefix)) throw new Error('Invalid album object prefix');
    return `${prefix}/${row.album_id}/${row.id}/${name}`;
}
const conflict = () => httpError(409, 'UPLOAD_CHANGED', '上传状态已变化，请重试');

const unauthorized = () => httpError(401, 'TRANSFER_UNAUTHORIZED', '传输凭证无效或已过期');
const albumMissing = () => httpError(404, 'ALBUM_NOT_FOUND', '相册已不可用');
const photoMissing = () => httpError(404, 'PHOTO_NOT_FOUND', '照片已不可用');
const membershipChanged = () => httpError(403, 'MEMBERSHIP_CHANGED', '相册访问权限已变更');


function authorizedMedia(row, claims, uploading) {
    if (claims.exp <= Date.now() / 1000) throw unauthorized();
    if (!row) throw albumMissing();
    if (!row.activeMember || row.grantID !== claims.grantID || !row.admitted) throw membershipChanged();
    if (uploading ? row.access !== 'contribute' : claims.component !== 'thumbnail' && row.access === 'view')
        throw httpError(403, 'MEDIA_PERMISSION', '当前相册权限不允许此操作');
    if (!row.id || (uploading
        ? row.author !== claims.sub || !['pending','ready'].includes(row.state)
        : row.state !== 'ready')) throw photoMissing();
    if (row.state === 'pending' && row.created <= Date.now() - 86400000)
        throw httpError(410, 'UPLOAD_EXPIRED', '上传已超过 24 小时，请重新选择原件');
    return { ...row, components: uploading ? JSON.parse(row.manifest) : readableManifest(row) };
}

// NAS uses the shared media rows with its existing transfer response contract.
export async function transferRow(env, claims, album, item, action) {
    if (claims.action !== action || claims.album !== album || claims.item_id !== item)
        throw httpError(403, 'TRANSFER_FORBIDDEN', '传输会话与相册不符');
    const row = await mediaSnapshot(env.CLOUDSTORAGE_DB,album,claims.sub,item);
    if (!row?.activeMember || row.grantID !== claims.grantID) throw membershipChanged();
    const uploading = action === 'friend-upload';
    if (uploading ? row.access !== 'contribute' : claims.component !== 'thumbnail' && row.access === 'view')
        throw httpError(403, 'MEDIA_PERMISSION', '当前相册权限不允许此操作');
    if (!row.id || (uploading ? row.author !== claims.sub || row.state === 'deleting' : row.state !== 'ready'))
        throw conflict();
    if (row.state === 'pending' && row.created <= Date.now()-86400000)
        throw httpError(410, 'UPLOAD_EXPIRED', '上传已超过 24 小时，请重新选择原件');
    return { ...row, components: uploading ? JSON.parse(row.manifest) : readableManifest(row) };
}

export async function workerTransferRow(env, claims, album, item, action, component) {
    if (claims.action !== action || claims.album !== album || claims.item_id !== item ||
        (action === 'friend-download' && claims.component !== component))
        throw httpError(403, 'TRANSFER_FORBIDDEN', '传输会话与相册不符');
    const snapshot = await env.CLOUDSTORAGE_DB.prepare(mediaSnapshotSQL('TRUE'))
        .bind(claims.sub,item,album).first();
    return authorizedMedia(snapshot,claims,action === 'friend-upload');
}

function checkComponent(row, name) {
    if (!Object.hasOwn(row.components, name)) throw photoMissing();
    return row.components[name];
}

async function multipart(env, db, bucket, row, name) {
    const args = [row.album_id, row.id, name];
    const lookup = db
        .prepare('SELECT upload_id FROM friend_album_transfers WHERE album_id=? AND item=? AND component=?')
        .bind(...args);
    let current = await lookup.first();
    const key = keyFor(env, row, name);
    if (!current) {
        const transfer = await createMultipartUpload(
            bucket,
            key,
            name === 'thumbnail' && !row.components[name].keyID ? 'image/jpeg' : 'application/octet-stream',
        );
        try {
            const result = await db
                .prepare(
                    `INSERT OR IGNORE INTO friend_album_transfers SELECT ?,?,?,?
                WHERE EXISTS(SELECT 1 FROM friend_album_media WHERE album_id=? AND id=? AND state='pending')`,
                )
                .bind(...args, transfer.uploadId, row.album_id, row.id)
                .run();
            if (result.meta.changes) return transfer;
        } catch (error) {
            await transfer.abort();
            throw error;
        }
        await transfer.abort();
        current = await lookup.first();
        if (!current) throw conflict();
    }
    return resumeMultipartUpload(bucket, key, current.upload_id);
}

export async function putPart(env, row, name, number, request) {
    const info = checkComponent(row, name);
    const length = Math.min(partSize, info.size - partSize * (number - 1));
    if (row.state !== 'pending') throw conflict();
    if (
        !Number.isSafeInteger(number) ||
        number < 1 ||
        length < 1 ||
        !request.body ||
        Number(request.headers.get('Content-Length')) !== length
    )
        throw httpError(400, 'PART_SIZE', '分片大小不匹配');
    const db = env.CLOUDSTORAGE_DB;
    const upload = await multipart(env, db, requireBucket(env), row, name);
    const part = await upload.uploadPart(number, request.body);
    await db
        .prepare(
            `INSERT INTO friend_album_parts SELECT ?,?,?,?,?
        WHERE EXISTS(SELECT 1 FROM friend_album_media WHERE album_id=? AND id=? AND state='pending')
        ON CONFLICT(album_id,item,component,number)
        DO UPDATE SET etag=excluded.etag`,
        )
        .bind(row.album_id, row.id, name, number, part.etag, row.album_id, row.id)
        .run();
}

export async function status(db, row) {
    const { results } = await db
        .prepare('SELECT component,number FROM friend_album_parts WHERE album_id=? AND item=? ORDER BY number')
        .bind(row.album_id, row.id)
        .all();
    const parts = Object.fromEntries(Object.keys(row.components).map((name) => [name, []]));
    for (const part of results) parts[part.component].push(part.number);
    return { ready: row.state === 'ready', partSize, parts };
}

async function seal(env, db, bucket, row, name, info) {
    const key = keyFor(env, row, name);
    if (!(await bucket.head(key))) {
        const parts = await db
            .prepare(
                'SELECT number AS partNumber,etag FROM friend_album_parts WHERE album_id=? AND item=? AND component=? ORDER BY number',
            )
            .bind(row.album_id, row.id, name)
            .all();
        if (parts.results.length !== Math.ceil(info.size / partSize))
            throw httpError(409, 'MISSING_PARTS', '原件尚未全部上传');
        const upload = await multipart(env, db, bucket, row, name);
        try {
            await upload.complete(parts.results);
        } catch (error) {
            if (!(await bucket.head(key))) throw error;
        }
    }
    const object = await bucket.get(key);
    if (object?.size !== info.size) throw conflict();
    const stream = new crypto.DigestStream('SHA-256');
    await object.body.pipeTo(stream);
    const hash = Array.from(new Uint8Array(await stream.digest), (b) => b.toString(16).padStart(2, '0')).join(
        '',
    );
    if (hash !== info.sha256) throw httpError(422, 'INTEGRITY_ERROR', '原件校验失败，请取消后重新选择');
}

export async function finish(env, row, claims) {
    if (row.state === 'ready') return false;
    const db = env.CLOUDSTORAGE_DB;
    const snapshot = mediaSnapshotSQL('TRUE');
    const scope = [claims.sub,row.id,row.album_id];
    try {
        for (const [name, info] of Object.entries(row.components))
            await seal(env, db, requireBucket(env), row, name, info);
    } catch (error) {
        authorizedMedia(await db.prepare(snapshot).bind(...scope).first(),claims,true);
        throw error;
    }
    const args = [row.album_id, row.id];
    const ready = "EXISTS(SELECT 1 FROM friend_album_media WHERE album_id=? AND id=? AND state='ready')";
    const [publication, , , , result] = await db.batch([
        db.prepare(`UPDATE friend_album_media SET state='ready' WHERE album_id=? AND id=?
            AND EXISTS(SELECT 1 FROM (${snapshot}) WHERE activeMember IS NOT NULL AND grantID=?
            AND admitted AND access='contribute' AND author=? AND state='pending' AND created>? AND ?>unixepoch())`)
            .bind(...args,...scope,claims.grantID,claims.sub,Date.now()-86400000,claims.exp),
        advanceAlbumRevision(db,row.album_id),
        db.prepare(`DELETE FROM friend_album_parts WHERE album_id=? AND item=? AND ${ready}`).bind(...args,...args),
        db.prepare(`DELETE FROM friend_album_transfers WHERE album_id=? AND item=? AND ${ready}`).bind(...args,...args),
        db.prepare(snapshot).bind(...scope)
    ]);
    if (publication.meta.changes) return true;
    authorizedMedia(result.results[0],claims,true);
    if (result.results[0].state === 'ready') return false;
    throw conflict();
}

export async function readComponent(env, row, name, claims, range, waitUntil) {
    if (row.state !== 'ready' || claims.component !== name)
        throw httpError(403, 'TRANSFER_FORBIDDEN', '下载会话与原件不符');
    const info = checkComponent(row, name);
    const requested = parseRangeHeader(range, info.size);
    if (requested === false) {
        return new Response(null, {status:416, headers:{
            'Content-Range':'bytes */'+info.size, 'Accept-Ranges':'bytes', 'Cache-Control':'private, no-store'
        }});
    }
    const lease = await acquireDownload(env.CLOUDSTORAGE_DB, row.album_id, claims.sub, row.id, name);
    try {
        const { object, range: actual } = await getObjectForResponse(requireBucket(env), keyFor(env, row, name), requested);
        const response = objectResponse(object, requested ? actual : null);
        return lease ? limitBody(response, lease, waitUntil) : response;
    } catch (error) {
        await lease?.release();
        if (error.code === 'OBJECT_NOT_FOUND') throw photoMissing();
        throw error;
    }
}

export async function cleanupFriendUploads(env) {
    const db = env.CLOUDSTORAGE_DB;
    const bucket = requireBucket(env);
    await db.prepare('DELETE FROM friend_album_delete_receipts WHERE expires<=?').bind(Date.now()).run();
    const cutoff = Date.now() - 86400000;
    const { results } = await db
        .prepare(
            "SELECT * FROM friend_album_media WHERE (state='pending' AND created<?) OR state='deleting' ORDER BY created LIMIT 20",
        )
        .bind(cutoff)
        .all();
    const failures = [];
    for (const row of results) {
        try {
            await cleanupUpload(env, db, bucket, row, cutoff);
        } catch (error) {
            failures.push(error);
        }
    }
    if (failures.length) throw new AggregateError(failures, 'Album media cleanup will retry');
}

async function cleanupUpload(env, db, bucket, row, cutoff) {
    const args = [row.album_id, row.id];
    const mark = await db
        .prepare(
            "UPDATE friend_album_media SET state='deleting' WHERE album_id=? AND id=? AND (state='deleting' OR (state='pending' AND created<?))",
        )
        .bind(...args,cutoff)
        .run();
    if (!mark.meta.changes) return;
    const transfers = await db
        .prepare('SELECT * FROM friend_album_transfers WHERE album_id=? AND item=?')
        .bind(...args)
        .all();
    for (const transfer of transfers.results) {
        try {
            await resumeMultipartUpload(
                bucket,
                keyFor(env, row, transfer.component),
                transfer.upload_id,
            ).abort();
        } catch (err) {
            if (!/NoSuchUpload|does not exist|10024/i.test(String(err))) throw err;
        }
    }
    await bucket.delete(Object.keys(JSON.parse(row.manifest)).map((n) => keyFor(env, row, n)));
    const deleting = "album_id=? AND id=? AND state='deleting'";
    const explicitlyDeleted = `EXISTS(SELECT 1 FROM friend_album_deleted_media d
        WHERE d.album_id=friend_album_media.album_id AND d.item=friend_album_media.id)`;
    await db.batch([
        db.prepare('DELETE FROM friend_album_parts WHERE album_id=? AND item=?').bind(...args),
        db.prepare('DELETE FROM friend_album_transfers WHERE album_id=? AND item=?').bind(...args),
        db.prepare(`UPDATE friend_album_media SET state='deleted', bytes=0, manifest='{}'
            WHERE ${deleting} AND ${explicitlyDeleted}`).bind(...args),
        db.prepare(`DELETE FROM friend_album_media WHERE ${deleting} AND NOT ${explicitlyDeleted}`).bind(...args),
    ]);
}
