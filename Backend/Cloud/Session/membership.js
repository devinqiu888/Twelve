import { authority } from './albumAuthority.js';
import { httpError } from '../errors.js';

const missing = () => httpError(404, 'INVITATION_NOT_FOUND', '邀请已失效，请联系相册管理员');
const ownerOnly = () => httpError(403, 'OWNER_REQUIRED', '只有相册所有者可以管理成员');
export const activeAlbum = "NOT EXISTS(SELECT 1 FROM friend_album_lifecycle l WHERE l.album_id=a.id AND l.dissolved=1)";
export const membershipGeneration = "COALESCE(p.id,'owner')";
export const deletionAuthority = "(m.member IS NOT NULL AND (a.owner=m.member OR m.assistant=1))";
export const membershipETag = generation => `"membership-${generation}"`;

const albumFull = () => httpError(409,'ALBUM_FULL','此共享相册已达到 50 台设备上限');
// Count the owner even if an older album is missing its owner membership row.
const albumRoom = `(SELECT COUNT(*) FROM friend_album_members enrolled
    WHERE enrolled.album_id=a.id AND enrolled.member<>a.owner)<49`;
const modeSQL = "COALESCE(s.mode,'approval')";
const invitationInfo = `SELECT a.id,a.title,${modeSQL} AS mode,
    CASE WHEN m.member IS NOT NULL THEN 'joined' ELSE COALESCE(r.status,'new') END AS status
    FROM friend_albums a LEFT JOIN friend_album_settings s ON s.album_id=a.id
    LEFT JOIN friend_album_members m ON m.album_id=a.id AND m.member=?
    LEFT JOIN friend_album_applications r ON r.album_id=a.id AND r.member=? AND (r.invitation=a.invitation OR r.status='pending')
    WHERE a.invitation=? AND ${activeAlbum} AND NOT EXISTS(SELECT 1 FROM friend_album_settings e WHERE e.album_id=a.id AND e.expires>0 AND e.expires<=?)`;

export function advanceAlbumRevision(db, albumID) {
    return db.prepare(`INSERT INTO friend_album_lifecycle(album_id,revision) SELECT ?,1 WHERE changes()>0
        ON CONFLICT(album_id) DO UPDATE SET revision=revision+1`).bind(albumID);
}

export async function previewInvitation(db, member, invitation) {
    if (typeof invitation !== 'string') throw missing();
    const info = await db.prepare(invitationInfo).bind(member,member,invitation,Date.now()).first();
    if (!info) throw missing();
    return info;
}

function textField(value, max) {
    if (typeof value !== 'string' || value.trim().length > max)
        throw httpError(400,'INVALID_FIELD','请检查称呼和留言长度');
    return value.trim();
}

export async function applyToAlbum(db, member, input, perAlbumCapacity = false) {
    const room = perAlbumCapacity ? albumRoom : 'TRUE';
    const name = textField(input.name ?? '', 40);
    const note = textField(input.note ?? '', 200);
    const invitation = input.invitation;
    const preview = await previewInvitation(db, member, invitation);
    if (preview.status === 'joined') return preview;
    if (!name) throw httpError(400,'NAME_REQUIRED','请填写管理员能认出的称呼');

    // Eligibility, current link and join mode are evaluated inside the same write transaction.
    const [,,, result, capacity] = await db.batch([
        db.prepare(`INSERT INTO friend_album_applications(id,album_id,member,invitation,name,note,status,created)
            SELECT ?,a.id,?,a.invitation,?,?,CASE WHEN s.mode='link' THEN 'approved' ELSE 'pending' END,?
            FROM friend_albums a LEFT JOIN friend_album_settings s ON s.album_id=a.id
            WHERE a.invitation=? AND ${activeAlbum} AND ${modeSQL}<>'paused' AND (${modeSQL}<>'link' OR ${room}) AND a.owner<>? AND NOT EXISTS(SELECT 1 FROM friend_album_settings e WHERE e.album_id=a.id AND e.expires>0 AND e.expires<=?)
            ON CONFLICT(album_id,member) DO UPDATE SET id=excluded.id,invitation=excluded.invitation,
            name=excluded.name,note=excluded.note,status=excluded.status,created=excluded.created
            WHERE friend_album_applications.status IN ('denied','removed') AND friend_album_applications.invitation<>excluded.invitation`)
            .bind(crypto.randomUUID(),member,name,note,Date.now(),invitation,member,Date.now()),
        db.prepare(`INSERT OR IGNORE INTO friend_album_members(album_id,member)
            SELECT r.album_id,r.member FROM friend_album_applications r JOIN friend_albums a ON a.id=r.album_id
            WHERE a.invitation=? AND ${activeAlbum} AND r.member=? AND r.status='approved' AND ${room}`).bind(invitation,member),
        advanceAlbumRevision(db,preview.id),
        db.prepare(invitationInfo).bind(member,member,invitation,Date.now()),
        db.prepare(`SELECT ${room} AS available FROM friend_albums a WHERE id=?`).bind(preview.id)
    ]);
    const info = result.results[0];
    if (!info) throw missing();
    if (info.status !== 'joined' && info.mode === 'link' && !capacity.results[0]?.available) throw albumFull();
    if (info.status === 'new' && info.mode === 'paused') throw httpError(403,'INVITES_PAUSED','管理员已暂停邀请');
    return info;
}

export async function myApplications(db, member) {
    return (await db.prepare(`SELECT a.id,a.title,r.status FROM friend_album_applications r
        JOIN friend_albums a ON a.id=r.album_id WHERE r.member=? AND r.status IN ('pending','denied')
        ORDER BY r.created DESC`).bind(member).all()).results;
}

export async function members(db, album, user) {
    const role = await authority(db,album.id,user);
    if (!role.owner && !role.assistant) throw ownerOnly();
    const [settings,requests,active,offer] = await db.batch([
        db.prepare('SELECT mode,expires FROM friend_album_settings WHERE album_id=?').bind(album.id),
        db.prepare(`SELECT id,name,note,created FROM friend_album_applications WHERE album_id=? AND status='pending'
            ORDER BY created`).bind(album.id),
        db.prepare(`SELECT r.id,r.name,r.created,m.access AS access,m.assistant AS assistant
            FROM friend_album_members m JOIN friend_album_applications r
            ON r.album_id=m.album_id AND r.member=m.member WHERE m.album_id=? AND m.member<>? ORDER BY r.created`).bind(album.id,album.owner),
        db.prepare('SELECT r.name FROM friend_album_handoffs h JOIN friend_album_applications r ON r.album_id=h.album_id AND r.member=h.recipient WHERE h.album_id=? AND h.expires>?').bind(album.id,Date.now())
    ]);
    return { isOwner:role.owner, expires:settings.results[0]?.expires ?? 0, offeredTo:offer.results[0]?.name ?? null, mode:settings.results[0]?.mode ?? 'approval', requests:requests.results, members:active.results };
}

export async function changeMembers(db, album, user, input, perAlbumCapacity = false) {
    const role = await authority(db,album.id,user);
    const review = input.action === 'approve' || input.action === 'deny';
    if (!role.owner && !(role.assistant && review)) throw ownerOnly();
    await updateMembership(db,album,user,input,perAlbumCapacity);
    return members(db,album,user);
}

// The site administrator has an independent authenticated entry point. Keep membership
// transitions, capacity limits and the current-owner write guards common to both callers.
export async function moderateMember(db,albumID,input,perAlbumCapacity=true) {
    if (!['approve','deny','remove','access'].includes(input.action)) throw ownerOnly();
    const album=await db.prepare(`SELECT id,owner FROM friend_albums a WHERE id=? AND ${activeAlbum}`).bind(albumID).first();
    if (!album) throw missing();
    await updateMembership(db,album,album.owner,input,perAlbumCapacity);
}

async function updateMembership(db,album,user,{action,id,mode,access,days},perAlbumCapacity) {
    const room = perAlbumCapacity ? albumRoom : 'TRUE';
    const review = action === 'approve' || action === 'deny';
    const owns = `EXISTS(SELECT 1 FROM friend_albums a WHERE id=? AND owner=? AND ${activeAlbum})`;
    if (action === 'cancelOffer') {
        await db.prepare(`DELETE FROM friend_album_handoffs WHERE album_id=? AND ${owns}`).bind(album.id,album.id,user).run();
        return;
    }
    if (action === 'access' && ['view','download','contribute'].includes(access)) {
        const saved = await db.prepare(`INSERT INTO friend_album_members(album_id,member,access) SELECT m.album_id,m.member,?
            FROM friend_album_members m JOIN friend_album_applications r ON m.album_id=r.album_id AND m.member=r.member
            WHERE m.album_id=? AND r.id=? AND m.member<>? AND ${owns}
            ON CONFLICT(album_id,member) DO UPDATE SET access=excluded.access`).bind(access,album.id,id,user,album.id,user).run();
        if (!saved.meta.changes) throw ownerOnly();
        return;
    }
    if (action === 'expiry' && ['0','1','7','30'].includes(days)) {
        const expires = days === '0' ? 0 : Date.now()+Number(days)*86400000;
        await db.prepare(`INSERT INTO friend_album_settings(album_id,expires) SELECT ?,? WHERE ${owns}
            ON CONFLICT(album_id) DO UPDATE SET expires=excluded.expires`).bind(album.id,expires,album.id,user).run();
        return;
    }
    if (action === 'mode' && ['approval','link','paused'].includes(mode)) {
        await db.prepare(`INSERT INTO friend_album_settings(album_id,mode) SELECT ?,? WHERE ${owns}
            ON CONFLICT(album_id) DO UPDATE SET mode=excluded.mode`).bind(album.id,mode,album.id,user).run();
    } else if (['approve','deny','remove'].includes(action) && typeof id === 'string') {
        const next = {approve:'approved',deny:'denied',remove:'removed'}[action];
        const previous = action === 'remove' ? 'approved' : 'pending';
        const approvalRoom = action === 'approve' && perAlbumCapacity
            ? `AND (EXISTS(SELECT 1 FROM friend_album_members m WHERE m.album_id=friend_album_applications.album_id
                AND m.member=friend_album_applications.member) OR EXISTS(SELECT 1 FROM friend_albums a
                WHERE a.id=friend_album_applications.album_id AND ${room}))`
            : '';
        const writes = [db.prepare(`UPDATE friend_album_applications SET status=?,
            invitation=(SELECT invitation FROM friend_albums WHERE id=?) WHERE id=? AND album_id=?
            AND member<>(SELECT owner FROM friend_albums WHERE id=?) AND status=? ${approvalRoom} AND (${owns}
            OR (?=1 AND EXISTS(SELECT 1 FROM friend_album_members WHERE album_id=? AND member=? AND assistant=1)))`)
            .bind(next,album.id,id,album.id,album.id,previous,album.id,user,review?1:0,album.id,user)];
        if (action === 'approve') writes.push(db.prepare(`INSERT OR IGNORE INTO friend_album_members(album_id,member)
            SELECT r.album_id,r.member FROM friend_album_applications r JOIN friend_albums a ON a.id=r.album_id
            WHERE r.id=? AND r.album_id=? AND r.status='approved' AND ${room}`).bind(id,album.id));
        if (action === 'remove') writes.push(db.prepare(`DELETE FROM friend_album_members WHERE album_id=? AND member IN
            (SELECT member FROM friend_album_applications WHERE id=? AND album_id=? AND status='removed')`).bind(album.id,id,album.id));
        if (action !== 'deny') writes.push(advanceAlbumRevision(db,album.id));
        writes.push(db.prepare(`SELECT r.status, ${room} AS available, EXISTS(SELECT 1 FROM friend_album_members m
            WHERE m.album_id=r.album_id AND m.member=r.member) AS joined
            FROM friend_album_applications r JOIN friend_albums a ON a.id=r.album_id WHERE r.id=? AND r.album_id=?`).bind(id,album.id));
        const results = await db.batch(writes);
        const current = results.at(-1).results[0];
        if (action === 'approve' && current && !current.joined && !current.available &&
            ['pending','approved'].includes(current.status)) throw albumFull();
        if (current?.status !== next) throw httpError(409,'STALE_REQUEST','成员状态已变化，请刷新');
    } else throw httpError(400,'INVALID_ACTION','未知的成员管理操作');
    return;
}

export async function membershipGrant(db, album, user) {
    const row = await db.prepare(`SELECT ${membershipGeneration} AS grantID FROM friend_album_members m
        LEFT JOIN friend_album_applications p ON p.album_id=m.album_id AND p.member=m.member
        WHERE m.album_id=? AND m.member=?`).bind(album,user).first();
    return row?.grantID;
}

// One consistent snapshot per stage. A ticket never substitutes for a fresh membership check.
export const mediaSnapshotSQL = admission => `SELECT f.*, m.member AS activeMember, (${admission}) AS admitted, ${membershipGeneration} AS grantID,
        (SELECT key_id FROM friend_album_encryption WHERE album_id=a.id) AS albumKeyID,
        EXISTS(SELECT 1 FROM friend_album_legacy_media lm WHERE lm.album_id=f.album_id AND lm.item=f.id
            AND lm.manifest=f.manifest) AS legacyAtActivation,
        CASE WHEN a.owner=m.member THEN 'contribute' ELSE m.access END AS access
        FROM friend_albums a LEFT JOIN friend_album_members m ON m.album_id=a.id AND m.member=?
        LEFT JOIN friend_album_applications p ON p.album_id=m.album_id AND p.member=m.member
        LEFT JOIN friend_album_media f ON f.album_id=a.id AND f.id=?
        WHERE a.id=? AND ${activeAlbum}`;

export function mediaSnapshot(db, album, user, item) {
    return db.prepare(mediaSnapshotSQL('TRUE')).bind(user,item,album).first();
}
