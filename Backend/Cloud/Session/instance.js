import { httpError } from '../errors.js';

export async function instanceName(db, fallback) {
    const row = await db.prepare('SELECT name FROM friend_album_instance WHERE id=1').first();
    return row?.name ?? fallback;
}

async function digest(value) {
    const bytes = await crypto.subtle.digest('SHA-256', new TextEncoder().encode(value));
    return Array.from(new Uint8Array(bytes), b => b.toString(16).padStart(2, '0')).join('');
}

export async function getInstance(env, member) {
    const db = env.CLOUDSTORAGE_DB;
    const row = await db.prepare('SELECT * FROM friend_album_instance WHERE id=1').first();
    const isAdmin = env.INSTANCE_ACCOUNTS && row.admin_member === member;
    const view = {
        name: row.name ?? env.FRIEND_ALBUM_NAME ?? 'Twelve',
        isAdmin, claimable: env.INSTANCE_ACCOUNTS && row.admin_member === null,
        canCreate: isAdmin || row.create_policy === 'members',
    };
    if (!isAdmin) return view;
    const usage = await db.prepare(`SELECT (SELECT COUNT(*) FROM friend_albums) AS albums,
        COALESCE(SUM(CASE WHEN state='ready' THEN bytes ELSE 0 END),0) AS storedBytes,
        COALESCE(SUM(CASE WHEN state!='ready' THEN bytes ELSE 0 END),0) AS reservedBytes FROM friend_album_media`).first();
    return { ...view, settings: { createPolicy: row.create_policy, defaultAlbumMiB: row.default_album_mib },
        usage: { ...usage, limitBytes: Math.floor(Number(env.FRIEND_ALBUM_TOTAL_GIB || 50) * 1024 ** 3) } };
}

export async function claimInstance(env, member, input) {
    if (!env.INSTANCE_ACCOUNTS) throw httpError(403, 'ACCOUNT_REQUIRED', '认领服务需要账号登录');
    const code = input?.code;
    if (typeof code !== 'string' || !/^[0-9a-f]{32}$/.test(code)) throw httpError(400, 'PAIRING_CODE', '管理员配对码格式无效');
    const result = await env.CLOUDSTORAGE_DB.prepare(`UPDATE friend_album_instance
        SET admin_member=?,pairing_hash=NULL,pairing_until=NULL WHERE id=1 AND admin_member IS NULL
        AND pairing_hash=? AND pairing_until>?`).bind(member, await digest(code), Date.now()).run();
    if (!result.meta.changes) throw httpError(409, 'PAIRING_UNAVAILABLE', '配对码已过期、已使用或已更换');
    return getInstance(env, member);
}

export async function editInstance(env, member, input) {
    const name = typeof input?.name === 'string' ? input.name.trim() : '';
    const mib = input?.defaultAlbumMiB;
    if (!name || name.length > 80 || !['members','admin'].includes(input?.createPolicy)
            || !Number.isSafeInteger(mib) || mib < 1 || mib > 1048576)
        throw httpError(400, 'INSTANCE_SETTINGS', '请核对服务名称、创建权限及容量（1–1048576 MiB）');
    if (!env.INSTANCE_ACCOUNTS) throw httpError(403, 'ADMIN_REQUIRED', '需要服务管理员权限');
    const result = await env.CLOUDSTORAGE_DB.prepare(`UPDATE friend_album_instance SET name=?,create_policy=?,
        default_album_mib=? WHERE id=1 AND admin_member=?`).bind(name, input.createPolicy, mib, member).run();
    if (!result.meta.changes) throw httpError(403, 'ADMIN_REQUIRED', '需要服务管理员权限');
    return getInstance(env, member);
}
