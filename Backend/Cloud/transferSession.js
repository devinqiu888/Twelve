import { httpError } from './errors.js';

const textEncoder = new TextEncoder();

function base64UrlEncode(input) {
    const bytes = input instanceof Uint8Array ? input : textEncoder.encode(input);
    let binary = '';
    for (const byte of bytes) binary += String.fromCharCode(byte);
    return btoa(binary).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/g, '');
}

function decodeBase64Url(value) {
    return Uint8Array.from(atob(value.replace(/-/g, '+').replace(/_/g, '/')), char => char.charCodeAt(0));
}

function signingKey(env, usage) {
    if (!env.CLOUDSTORAGE_TRANSFER_SECRET) throw new Error('CLOUDSTORAGE_TRANSFER_SECRET is not configured');
    return crypto.subtle.importKey('raw', textEncoder.encode(env.CLOUDSTORAGE_TRANSFER_SECRET),
        { name: 'HMAC', hash: 'SHA-256' }, false, [usage]);
}

export async function signTransferSession(env, payload, ttlSeconds = 900) {
    const now = Math.floor(Date.now() / 1000);
    const body = {
        ...payload,
        iat: now,
        exp: now + ttlSeconds,
        jti: crypto.randomUUID()
    };
    const payloadPart = base64UrlEncode(JSON.stringify(body));
    const key = await signingKey(env, 'sign');
    const signature = await crypto.subtle.sign('HMAC', key, textEncoder.encode(payloadPart));
    const signaturePart = base64UrlEncode(new Uint8Array(signature));
    return {
        session_key: `${payloadPart}.${signaturePart}`,
        expires_at: new Date(body.exp * 1000).toISOString()
    };
}

// The v1 wire format is shared by the NAS and the two Workers.
export async function readTransferClaims(authorization, env) {
    const denied = () => httpError(401, 'TRANSFER_UNAUTHORIZED', '传输凭证无效或已过期');
    const match = /^Bearer ([A-Za-z0-9_-]+)\.([A-Za-z0-9_-]{43})$/.exec(authorization || '');
    if (!match) throw denied();
    const [, body, signature] = match;
    const key = await signingKey(env, 'verify');
    const bytes = decodeBase64Url(signature);
    if (base64UrlEncode(bytes) !== signature ||
        !await crypto.subtle.verify('HMAC', key, bytes, textEncoder.encode(body))) throw denied();

    let claims;
    try {
        claims = JSON.parse(new TextDecoder('utf-8', { fatal: true }).decode(decodeBase64Url(body)));
    } catch { throw denied(); }
    const hasScope = claims && ['sub', 'grantID', 'album', 'item_id'].every(field =>
        typeof claims[field] === 'string' && claims[field].length > 0);
    if (!hasScope || !Number.isSafeInteger(claims.exp) || claims.exp <= Date.now() / 1000) throw denied();
    if (claims.action === 'friend-upload' && claims.component === undefined) return claims;
    if (claims.action === 'friend-download' && ['original','paired','thumbnail'].includes(claims.component)) return claims;
    throw denied();
}
