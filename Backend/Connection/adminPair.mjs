import { randomBytes, createHash } from 'node:crypto';
import { qrcode } from './vendor/qrcode.mjs';

export function newAdminPair(origin) {
    const url = new URL(origin);
    if (url.protocol !== 'https:' || url.username || url.password || url.pathname !== '/' || url.search || url.hash)
        throw new Error('Provide the public HTTPS origin of the album API');
    const code = randomBytes(16).toString('hex');
    const hash = createHash('sha256').update(code).digest('hex');
    const expires = Date.now() + 10 * 60_000;
    const link = new URL('friendalbum://claim');
    link.searchParams.set('server', url.origin + '/friend-albums');
    link.searchParams.set('code', code);
    return { hash, expires, code, link: link.href };
}

export const pairUpdate = 'UPDATE friend_album_instance SET pairing_hash=?,pairing_until=? WHERE id=1 AND admin_member IS NULL';

export function showPair(pair) {
    const qr = qrcode(0, 'M');
    qr.addData(pair.link);
    qr.make();
    console.log(qr.createASCII(1, 4));
    console.log('管理员认领码（10 分钟有效）', pair.code);
    console.log('在 拾贰 中扫码，或打开', pair.link);
}
