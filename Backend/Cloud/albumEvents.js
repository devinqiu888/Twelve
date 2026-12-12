export function memberInbox(env, member) {
    const rooms = env.ALBUM_EVENTS;
    return rooms?.get(rooms.idFromName(member));
}

// Publication is a hint after commit. Losing a hint cannot undo a completed mutation.
export function publishAlbum(c, album, type, id, change) {
    if (!c.env.ALBUM_EVENTS) return;
    c.executionCtx.waitUntil((async () => {
        const recipients = change?.recipients ?? (await c.env.CLOUDSTORAGE_DB.prepare(
            'SELECT member FROM friend_album_members WHERE album_id=?'
        ).bind(album).all()).results.map(row => row.member);
        for (let i = 0; i < recipients.length; i += 8) {
            await Promise.all(recipients.slice(i, i + 8).map(async member => {
                const response = await memberInbox(c.env, member).fetch('https://room/publish', {
                    method: 'POST', body: JSON.stringify({ album, type, id, revision: change?.revision, state: change?.state })
                });
                if (!response.ok) throw new Error('album notification failed');
            }));
        }
    })());
}
