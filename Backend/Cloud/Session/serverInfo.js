// Both discovery and generated invites must advertise the same public base.
export function invitationBase(env) {
    return (env.FRIEND_ALBUM_INVITATION_BASE_URL || 'https://www.example.com/a').replace(/\/+$/, '');
}

export function serverInfo(env) {
    const transferOrigin = (env.CLOUDSTORAGE_TRANSFER_BASE_URL || 'https://cloudstorage.example.com').replace(/\/+$/, '');
    return {
        service: 'friend-album',
        version: 1,
        ...(env.FRIEND_ALBUM_DELETION_WRITES === "enabled" ? {capabilities: {dissolveAlbum: true, deletePhoto: true, leaveAlbum: true}} : {}),
        name: env.FRIEND_ALBUM_NAME || 'Twelve',
        storage: 'Cloudflare R2',
        transferBaseURL: env.FRIEND_ALBUM_TRANSFER_BASE_URL || transferOrigin + '/friend-albums',
        invitationBaseURL: invitationBase(env)
    };
}
