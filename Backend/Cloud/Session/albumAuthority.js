import {httpError} from '../errors.js';

const refused = () => httpError(403,'ROLE_REQUIRED','此操作需要当前相册所有者或指定接收人的授权');
const conflict = () => httpError(409,'ROLE_CHANGED','成员或管理员已变更，请刷新相册');
const day = 86400000;

export async function authority(db, album, user) {
    const row = await db.prepare(`SELECT a.owner=m.member AS owner, m.assistant AS assistant
        FROM friend_album_members m JOIN friend_albums a ON a.id=m.album_id
        WHERE m.album_id=? AND m.member=?`).bind(album,user).first();
    if (!row) throw refused();
    return {owner:!!row.owner,assistant:!!row.assistant};
}

export async function administer(db, album, user, input, verifyProof) {
    const {action,id,proof} = input;
    if (!verifyProof) throw httpError(403,'ACCOUNT_REQUIRED','此服务使用设备身份，管理员账号验证需要启用账号认证');
    if (!['delegate','undelegate','offer','accept','verify'].includes(action) ||
        typeof id !== 'string' || !/^[a-f0-9-]{1,36}$/i.test(id) || typeof proof !== 'string') throw refused();
    if (action !== 'accept' && album.owner !== user) throw refused();
    const scope = [album.id,action,id].join(':');
    let verified;
    try { verified = await verifyProof('Bearer '+proof,scope); }
    catch (error) {
        if (error.status === 401) throw httpError(403,'REAUTH_REQUIRED','请重新验证本账号后再操作');
        throw error;
    }
    if (verified !== user) throw refused();
    const ownerStill = 'EXISTS(SELECT 1 FROM friend_albums WHERE id=? AND owner=?)';
    if (action === 'verify') {
        if (!(await authority(db,album.id,user)).owner) throw refused();
        return {ok:true};
    }
    if (action === 'accept') {
        // The recipient must still be a member, and the offer must be from the current owner.
        const handoff = `SELECT h.sender FROM friend_album_handoffs h
            JOIN friend_album_members m ON m.album_id=h.album_id AND m.member=h.recipient
            JOIN friend_album_applications r ON r.album_id=m.album_id AND r.member=m.member
            WHERE h.album_id=? AND h.recipient=? AND r.id=? AND h.expires>?`;
        const [result] = await db.batch([
            db.prepare(`UPDATE friend_albums SET owner=? WHERE id=? AND owner=(${handoff})`)
                .bind(user,album.id,album.id,user,id,Date.now()),
            db.prepare(`INSERT OR IGNORE INTO friend_album_applications(id,album_id,member,invitation,name,note,status,created)
                SELECT ?,a.id,h.sender,a.invitation,'原所有者','','approved',? FROM friend_album_handoffs h JOIN friend_albums a ON a.id=h.album_id
                WHERE h.album_id=? AND h.recipient=? AND a.owner=h.recipient`).bind(crypto.randomUUID(),Date.now(),album.id,user),
            db.prepare(`UPDATE friend_album_members SET assistant=0,access='contribute' WHERE album_id=? AND member=? AND ${ownerStill}`).bind(album.id,user,album.id,user),
            db.prepare(`DELETE FROM friend_album_handoffs WHERE album_id=? AND recipient=? AND ${ownerStill}`).bind(album.id,user,album.id,user)
        ]);
        if (!result.meta.changes) throw conflict();
        return {ok:true};
    }
    const target = `FROM friend_album_applications r JOIN friend_album_members m ON m.album_id=r.album_id AND m.member=r.member
        WHERE r.album_id=? AND r.id=? AND m.member<>? AND ${ownerStill}`;
    const args = [album.id,id,user,album.id,user];
    const query = action === 'offer'
        ? db.prepare(`INSERT INTO friend_album_handoffs(album_id,sender,recipient,expires)
            SELECT r.album_id,?,r.member,? ${target}
            ON CONFLICT(album_id) DO UPDATE SET sender=excluded.sender,recipient=excluded.recipient,expires=excluded.expires`).bind(user,Date.now()+day,...args)
        : db.prepare(`INSERT INTO friend_album_members(album_id,member,assistant) SELECT r.album_id,r.member,? ${target}
            ON CONFLICT(album_id,member) DO UPDATE SET assistant=excluded.assistant`).bind(action==='delegate'?1:0,...args);
    if (!(await query.run()).meta.changes) throw conflict();
    return {ok:true};
}
