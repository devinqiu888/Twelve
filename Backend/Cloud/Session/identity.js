import { deviceIdentity } from './albumService.js';
import { httpError } from '../errors.js';

export function createIdentityVerifier({ mode = 'feedmebro', publicOrigin, authOrigin, fetchImpl = fetch }) {
    if (mode === 'device') return deviceIdentity;
    if (mode !== 'feedmebro' && mode !== 'selfhosted') throw new Error('Invalid AUTH_MODE');
    const origin = mode === 'feedmebro' ? 'https://api.example.com' : authOrigin;
    const url = new URL(origin);
    if (url.protocol !== 'https:' || url.origin !== origin) throw new Error('AUTH_ORIGIN must be an HTTPS origin');
    return async (authorization, scope) => {
        const denied = () => httpError(401, 'LOGIN_REQUIRED', '请先登录此实例的认证服务');
        if (!(scope ? /^Bearer fap1\.[a-f0-9]{64}$/ : /^Bearer fa1\.[a-f0-9]{64}$/).test(authorization || '')) throw denied();
        let member;
        try {
            const response = await fetchImpl(origin + (scope ? '/api/auth/friend-album/verify-admin' : '/api/auth/friend-album/verify'), {
                method: 'POST', headers: { Authorization: authorization, 'Content-Type': 'application/json' },
                body: JSON.stringify({ audience: publicOrigin + '/friend-albums', scope }),
                redirect: 'manual', signal: AbortSignal.timeout(8000),
            });
            if (response.status === 401 || response.status === 403) throw denied();
            if (!response.ok) throw new Error();
            ({ member } = await response.json());
            if (typeof member !== 'string' || !/^[a-f0-9]{64}$/.test(member)) throw new Error();
        } catch (error) {
            if (error.status === 401) throw error;
            throw httpError(503, 'AUTH_UNAVAILABLE', '暂时无法连接认证服务');
        }
        const bytes = await crypto.subtle.digest('SHA-256', new TextEncoder().encode(JSON.stringify([origin, member])));
        return Array.from(new Uint8Array(bytes), byte => byte.toString(16).padStart(2, '0')).join('');
    };
}
