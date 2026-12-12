import { effectiveQuota, requireMediaAccess } from './albumSettings.js';
import { activeAlbum, applyToAlbum, deletionAuthority, mediaSnapshot, membershipETag, membershipGeneration, membershipGrant, previewInvitation } from './membership.js';
import { httpError } from '../errors.js';
import { signTransferSession } from '../transferSession.js';
import { readableManifest, policy, validID } from './albumEncryption.js';

const uuid = /^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i;
const invalid = () => httpError(400, 'INVALID_INPUT', '相册参数无效');
const unavailable = () => httpError(404, 'ALBUM_NOT_FOUND', '相册不存在或当前设备无权访问');

export async function deviceIdentity(header) {
    const value = /^Bearer ([a-f0-9]{64})$/.exec(header || '')?.[1];
    if (!value) throw httpError(401, 'DEVICE_REQUIRED', '缺少设备身份');
    const digest = await crypto.subtle.digest('SHA-256', new TextEncoder().encode(value));
    return Array.from(new Uint8Array(digest), (b) => b.toString(16).padStart(2, '0')).join('');
}

function albumView(row, user, includeLifecycle) {
    return { id: row.id, title: row.title, shared: row.owner !== user, created: row.created, access: row.owner===user ? 'contribute' : (row.access ?? 'contribute'), assistant:!!row.assistant, handoffID:row.handoffID ?? null, pendingCount: row.pendingCount ?? 0, mediaVersion: row.mediaVersion, ...(includeLifecycle ? lifecycleView(row, user) : {}) };
}
function lifecycleView(row, user) {
    return { revision: row.revision ?? 0, canDeletePhotos: row.owner === user || !!row.canDeletePhotos,
        membershipETag: membershipETag(row.generation ?? 'owner') };
}

export async function albums(db, user, includeLifecycle = false) {
    const { results } = await db
        .prepare(
            `SELECT a.*, ${membershipGeneration} AS generation, ${deletionAuthority} AS canDeletePhotos, COALESCE(l.revision,0) AS revision, (SELECT key_id FROM friend_album_encryption WHERE album_id=a.id) AS keyID, m.access,m.assistant,
                (SELECT COUNT(*) || ':' || COALESCE(MAX(f.rowid),0) FROM friend_album_media f
                 WHERE f.album_id=a.id AND f.state='ready') AS mediaVersion,
                (SELECT p.id FROM friend_album_handoffs h JOIN friend_album_applications p ON p.album_id=h.album_id AND p.member=h.recipient
                 WHERE h.album_id=a.id AND h.recipient=m.member AND h.expires>?) AS handoffID,
                CASE WHEN a.owner=m.member OR m.assistant=1 THEN
                (SELECT COUNT(*) FROM friend_album_applications WHERE album_id=a.id AND status='pending') ELSE 0 END AS pendingCount
            FROM friend_albums a JOIN friend_album_members m
        ON a.id=m.album_id
        LEFT JOIN friend_album_applications p ON p.album_id=m.album_id AND p.member=m.member
        LEFT JOIN friend_album_lifecycle l ON l.album_id=a.id WHERE m.member=? AND COALESCE(l.dissolved,0)=0 ORDER BY a.created DESC`,
        )
        .bind(Date.now(),user)
        .all();
    return results.map((r) => ({...albumView(r, user, includeLifecycle), keyID:r.keyID}));
}

export async function create(db, user, { id, title, joinMode = 'approval' }, unlimited = false, keyID = null, includeLifecycle = false) {
    if (keyID !== null && !validID(keyID)) throw invalid();
    if (!['approval','link'].includes(joinMode)) throw invalid();
    if (!uuid.test(id) || typeof title !== 'string' || !title.trim() || title.length > 120) throw invalid();
    await db.batch([
        db
            .prepare(
                `INSERT INTO friend_albums(id,owner,title,invitation,created) SELECT ?,?,?,?,? WHERE
            EXISTS(SELECT 1 FROM friend_album_instance WHERE id=1 AND (create_policy='members' OR admin_member=?)) AND
            (? OR (SELECT COUNT(*) FROM friend_albums a WHERE owner=? AND ${activeAlbum}) < 20) ON CONFLICT(id) DO NOTHING`,
            )
            .bind(id, user, title.trim(), crypto.randomUUID(), Date.now(), user, Number(unlimited), user),
        db
            .prepare(
                `INSERT OR IGNORE INTO friend_album_members(album_id,member) SELECT id,owner FROM friend_albums a WHERE id=? AND owner=? AND ${activeAlbum}`,
            )
            .bind(id, user),
        db.prepare(`INSERT OR IGNORE INTO friend_album_settings(album_id,mode,limit_mib)
            SELECT a.id,?,s.default_album_mib FROM friend_albums a,friend_album_instance s
            WHERE a.id=? AND a.owner=? AND s.id=1 AND ${activeAlbum}`).bind(joinMode,id,user),
        ...(keyID === null ? [] : [db.prepare(`INSERT OR IGNORE INTO friend_album_encryption
            SELECT id,? FROM friend_albums a WHERE id=? AND owner=? AND ${activeAlbum} AND NOT EXISTS(SELECT 1 FROM friend_album_media WHERE album_id=?)`)
            .bind(keyID,id,user,id)]),
    ]);
    const row = await db.prepare(`SELECT a.*,l.revision,COALESCE(l.dissolved,0) AS dissolved FROM friend_albums a
        LEFT JOIN friend_album_lifecycle l ON l.album_id=a.id WHERE a.id=? AND a.owner=?`).bind(id, user).first();
    if (row?.dissolved) throw unavailable();
    if (!row && await db.prepare("SELECT 1 FROM friend_album_instance WHERE id=1 AND create_policy='admin' AND admin_member IS NOT ?").bind(user).first())
        throw httpError(403, 'CREATE_FORBIDDEN', '此服务仅允许管理员新建相册');
    if (!row) throw httpError(409, 'CREATE_LIMIT', '无法创建相册，每台设备最多创建 20 本');
    const encryption = await policy(db,id);
    if (encryption.keyID !== keyID) throw httpError(409,'KEY_CONFLICT','相册加密状态不符');
    return {...albumView(row, user, includeLifecycle),keyID};
}

export async function join(db, user, token, includeLifecycle = false) {
    const info = await previewInvitation(db,user,token);
    if (info.status !== 'joined') {
        if (info.mode !== 'link') throw httpError(426,'APPROVAL_REQUIRED','请更新 Twelve 后申请加入');
        const result = await applyToAlbum(db,user,{ invitation:token, name:'成员' });
        if (result.status !== 'joined') throw httpError(403,'APPROVAL_REQUIRED','需要管理员批准才能加入');
    }
    return {...albumView(await requireMember(db,user,info.id),user,includeLifecycle), keyID:(await policy(db,info.id)).keyID};
}

export async function requireMember(db, user, id) {
    const row = await db
        .prepare(
            `SELECT a.*,m.access,m.assistant,${membershipGeneration} AS generation,
            ${deletionAuthority} AS canDeletePhotos,COALESCE(l.revision,0) AS revision FROM friend_albums a JOIN friend_album_members m ON a.id=m.album_id
        LEFT JOIN friend_album_applications p ON p.album_id=m.album_id AND p.member=m.member
        LEFT JOIN friend_album_lifecycle l ON l.album_id=a.id
        WHERE a.id=? AND m.member=? AND COALESCE(l.dissolved,0)=0`,
        )
        .bind(id, user)
        .first();
    if (!row) throw unavailable();
    return row;
}

export async function invite(db, album, user, reset, publicBase) {
    let token = album.invitation;
    if (reset) {
        if (album.owner !== user) throw httpError(403, 'OWNER_REQUIRED', '只有相册所有者可以重置链接');
        token = crypto.randomUUID();
        const changed = await db
            .prepare(`UPDATE friend_albums AS a SET invitation=? WHERE id=? AND owner=? AND ${activeAlbum}`)
            .bind(token, album.id, user)
            .run();
        if (!changed.meta.changes) throw unavailable();
    }
    return { url: publicBase + '/' + token };
}

function checkedManifest(kind, components, keyID) {
    if (
        !['photo', 'livePhoto', 'video'].includes(kind) ||
        !components?.original ||
        (kind === 'livePhoto') !== Boolean(components.paired)
    )
        throw invalid();
    const manifest = {};
    for (const name of ['original', 'paired', 'thumbnail']) {
        const part = components[name];
        if (!part) continue;
        if ((part.keyID ?? null) !== keyID) throw httpError(409,'KEY_CONFLICT','加密状态已改变，请刷新相册');
        const limit = name === 'thumbnail' ? 256 * 1024 : (kind === 'video' || name === 'paired' ? 1024 : 100) * 1024 ** 2;
        const max = limit + (keyID ? 48 * Math.ceil(limit / 1048576) : 0);
        if (!Number.isSafeInteger(part.size) || part.size <= 0 || part.size > max)
            throw httpError(413, 'MEDIA_SIZE', '照片最大 100 MiB，视频最大 1 GiB');
        if (keyID && part.size % (1048576 + 48) !== 0 && part.size % (1048576 + 48) <= 48) throw invalid();
        if (
            typeof part.filename !== 'string' ||
            !part.filename.trim() ||
            part.filename.length > 255 ||
            /[\/\\\x00-\x1f]/.test(part.filename) ||
            !/^[a-f0-9]{64}$/.test(part.sha256)
        )
            throw invalid();
        manifest[name] = { filename: part.filename, size: part.size, sha256: part.sha256 };
        if (keyID) manifest[name].keyID = keyID;
    }
    return manifest;
}

async function session(env, user, album, item, action, component) {
    const grantID = await membershipGrant(env.CLOUDSTORAGE_DB,album,user);
    if (!grantID) throw unavailable();
    const signed = await signTransferSession(env, { grantID, sub: user, album, item_id: item, action, component }, 1800);
    return signed.session_key;
}

export async function upload(env, user, album, { id, kind, components }) {
    if (!uuid.test(id)) throw invalid();
    const db = env.CLOUDSTORAGE_DB;
    await requireMediaAccess(db,album,user,'upload');
    const {keyID} = await policy(db,album);
    const validated = checkedManifest(kind, components, keyID);
    const manifest = JSON.stringify(validated);
    const bytes = Object.values(validated).reduce((n, p) => n + p.size, 0);
    const plainBytes = part => part.size - (keyID ? 48 * Math.ceil(part.size / (1048576 + 48)) : 0);
    const originalBytes = plainBytes(validated.original) + (validated.paired ? plainBytes(validated.paired) : 0);
    const itemLimit = {photo:'COALESCE(l.photo_mib,100)',video:'COALESCE(l.video_mib,1024)',livePhoto:'COALESCE(l.live_mib,1124)'}[kind];
    const totalBudget = Number(env.FRIEND_ALBUM_TOTAL_GIB || 50) * 1024 ** 3;
    await db
        .prepare(
            `INSERT INTO friend_album_media(album_id,id,author,kind,manifest,bytes,created)
        SELECT ?,?,?,?,?,?,? FROM friend_albums a LEFT JOIN friend_album_settings l ON l.album_id=a.id
        JOIN friend_album_members m ON m.album_id=a.id AND m.member=?
        WHERE a.id=? AND (a.owner=m.member OR m.access='contribute')
        AND NOT EXISTS(SELECT 1 FROM friend_album_deleted_media WHERE album_id=a.id AND item=?)
        AND (SELECT key_id FROM friend_album_encryption WHERE album_id=a.id) IS ?
        AND ?<=1048576*${itemLimit}
        AND ?+(SELECT COALESCE(SUM(bytes),0) FROM friend_album_media WHERE album_id=a.id)<=1048576*${effectiveQuota}
        AND (? OR ?+(SELECT COALESCE(SUM(bytes),0) FROM friend_album_media)<=?)
        ON CONFLICT(album_id,id) DO NOTHING`,
        )
        .bind(
            album,
            id,
            user,
            kind,
            manifest,
            bytes,
            Date.now(),
            user,
            album,
            id,
            keyID,
            originalBytes,
            bytes,
            0,
            bytes,
            totalBudget,
        )
        .run();
    const row = await db
        .prepare('SELECT * FROM friend_album_media WHERE album_id=? AND id=?')
        .bind(album, id)
        .first();
    if (!row) {
        await requireMediaAccess(db,album,user,'upload');
        if (await db.prepare('SELECT 1 FROM friend_album_deleted_media WHERE album_id=? AND item=?').bind(album,id).first())
            throw httpError(409,'ITEM_CONFLICT','这项上传已变更，请重新选择');
        const max = await db.prepare(`SELECT ${itemLimit} AS mib FROM friend_albums a LEFT JOIN friend_album_settings l ON l.album_id=a.id WHERE a.id=?`).bind(album).first();
        if (max && originalBytes > max.mib * 1048576) throw httpError(413,'ITEM_LIMIT', '此相册的单项上限为 '+max.mib+' MiB');
        throw httpError(413,'ALBUM_FULL','相册或服务的可用容量不足');
    }
    if (row.author !== user || row.manifest !== manifest || row.kind !== kind || ['deleting','deleted'].includes(row.state)) {
        throw httpError(409, 'ITEM_CONFLICT', '这项上传已变更，请重新选择');
    }
    return { ready: row.state === 'ready', token: await session(env, user, album, id, 'friend-upload') };
}

function mediaView(row) {
    return { id: row.id, kind: row.kind, added: row.created, components: JSON.parse(row.manifest) };
}

function itemPage(db, album, after) {
    return db.prepare(`SELECT * FROM friend_album_media WHERE album_id=? AND state='ready'
        AND id>? ORDER BY id LIMIT 61`).bind(album,after || '');
}

function pageView(rows) {
    const page = rows.slice(0, 60).map(mediaView);
    return {items:page, after:rows.length > 60 ? page.at(-1).id : null};
}

export async function items(db, album, after) {
    return pageView((await itemPage(db,album,after).all()).results);
}

export async function workerItems(db, album, after, user) {
    const [access, media] = await db.batch([
        db.prepare(`SELECT COALESCE(l.revision,0) AS revision FROM friend_album_members m
            LEFT JOIN friend_album_lifecycle l ON l.album_id=m.album_id WHERE m.album_id=? AND m.member=?
            AND COALESCE(l.dissolved,0)=0`).bind(album,user),
        itemPage(db,album,after)
    ]);
    const current = access.results[0];
    if (!current) throw unavailable();
    return {...pageView(media.results), revision:current.revision};
}

export async function download(env, user, album, item, component) {
    const row = await mediaSnapshot(env.CLOUDSTORAGE_DB, album, user, item);
    if (!row || !row.activeMember) throw unavailable();
    if (component !== 'thumbnail' && row.access === 'view')
        throw httpError(403, 'MEDIA_PERMISSION', '当前相册权限不允许此操作');
    if (
        row.state !== 'ready' ||
        !['original', 'paired', 'thumbnail'].includes(component) ||
        !readableManifest(row)[component]
    )
        throw unavailable();
    const grant = await signTransferSession(env, { grantID: row.grantID, sub: user, album, item_id: item,
        action: 'friend-download', component }, 1800);
    return { token: grant.session_key };
}
