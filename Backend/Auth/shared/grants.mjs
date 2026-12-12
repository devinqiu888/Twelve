// Both deployments use the same scoped grant protocol. A grant has no login API privileges.
export async function digest(value) {
    const bytes = await crypto.subtle.digest('SHA-256', new TextEncoder().encode(value));
    return Array.from(new Uint8Array(bytes), byte => byte.toString(16).padStart(2, '0')).join('');
}

export function randomKey(prefix) {
    const bytes = crypto.getRandomValues(new Uint8Array(32));
    return prefix + Array.from(bytes, byte => byte.toString(16).padStart(2, '0')).join('');
}

const json = (body, status) => Response.json(body, { status, headers: { 'Cache-Control': 'no-store' } });
const unauthorized = () => json({ error: '请重新登录此相册服务' }, 401);

export async function grantRequest(request, { db, authenticate, activeUser }) {
    const path = new URL(request.url).pathname;
    const issueProof = path === '/api/auth/friend-album/admin-proof';
    const checkProof = path === '/api/auth/friend-album/verify-admin';
    const issue = path === '/api/auth/friend-album/session';
    if (!issue && !issueProof && !checkProof && path !== '/api/auth/friend-album/verify') return json({ error: '地址不存在' }, 404);
    if (request.method !== 'POST') return json({ error: '需要 POST 请求' }, 405);
    const token = /^Bearer ([^\s]{1,8192})$/.exec(request.headers.get('authorization') || '')?.[1];
    if (!token) return unauthorized();
    let audience, scope;
    try {
        ({ audience, scope } = await request.json());
        const url = new URL(audience);
        if (url.protocol !== 'https:' || audience !== url.origin + '/friend-albums') throw new Error();
    } catch { return json({ error: 'NAS 服务地址无效' }, 400); }

    if (issueProof || checkProof) {
        if (typeof scope !== 'string' || !/^[a-fA-F0-9-]{36}:(delegate|undelegate|offer|accept|verify):[a-fA-F0-9-]{1,36}$/.test(scope))
            return json({error:'管理员操作无效'},400);
        audience += '#' + scope;
    }
    if (issue || issueProof) {
        const user = await authenticate(token, issueProof);
        if (!user || !await activeUser(user)) return unauthorized();
        const grant = randomKey(issueProof ? 'fap1.' : 'fa1.');
        const expiresAt = Math.floor(Date.now() / 1000) + (issueProof ? 120 : 7 * 86400);
        await db.batch([
            db.prepare('DELETE FROM friend_album_grants WHERE expires_at <= ?').bind(Math.floor(Date.now()/1000)),
            db.prepare('INSERT INTO friend_album_grants (hash, user_id, audience, expires_at) VALUES (?,?,?,?)')
                .bind(await digest(grant), user, audience, expiresAt),
        ]);
        if (issueProof) return json({proof:grant},200);
        return json({ token: grant, member: await digest(JSON.stringify([audience, user])), expiresAt }, 200);
    }
    if (checkProof) {
        if (!/^fap1\.[a-f0-9]{64}$/.test(token)) return unauthorized();
        const row = await db.prepare('DELETE FROM friend_album_grants WHERE hash=? AND audience=? AND expires_at>? RETURNING user_id')
            .bind(await digest(token),audience,Math.floor(Date.now()/1000)).first();
        if (!row || !await activeUser(row.user_id)) return unauthorized();
        return json({member:await digest(JSON.stringify([audience.split('#')[0],row.user_id]))},200);
    }
    if (!/^fa1\.[a-f0-9]{64}$/.test(token)) return unauthorized();
    const row = await db.prepare('SELECT user_id FROM friend_album_grants WHERE hash=? AND audience=? AND expires_at>?')
        .bind(await digest(token), audience, Math.floor(Date.now()/1000)).first();
    if (!row || !await activeUser(row.user_id)) return unauthorized();
    return json({ member: await digest(JSON.stringify([audience, row.user_id])) }, 200);
}
