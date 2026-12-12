import { createIdentityVerifier } from './identity.js';

export function workerAuth(env) {
    const mode = env.FRIEND_ALBUM_AUTH_MODE || 'device';
    const publicOrigin = env.FRIEND_ALBUM_PUBLIC_ORIGIN;
    if (mode !== 'device') {
        const url = new URL(publicOrigin);
        if (url.protocol !== 'https:' || url.origin !== publicOrigin) throw new Error('Invalid FRIEND_ALBUM_PUBLIC_ORIGIN');
    }
    const verify = createIdentityVerifier({ mode, publicOrigin, authOrigin: env.FRIEND_ALBUM_AUTH_ORIGIN });
    const discovery = mode === 'feedmebro' ? { authentication: 'feedmebro-v1' }
        : mode === 'selfhosted' ? { authentication: 'album-account-v1', authenticationBaseURL: env.FRIEND_ALBUM_AUTH_ORIGIN } : {};
    return { verify, discovery, accounts: mode !== 'device' };
}
