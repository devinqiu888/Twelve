
export class AlbumEventRoom {
    constructor(ctx, env) { this.ctx = ctx; this.env = env; }

    async fetch(request) {
        if (request.method === 'POST') {
            const event = await request.json();
            const sockets = this.ctx.getWebSockets();
            if (sockets.length) {
                const member = sockets[0].deserializeAttachment().member;
                const active = await this.env.CLOUDSTORAGE_DB.prepare(
                    'SELECT 1 FROM friend_album_members WHERE album_id=? AND member=?'
                ).bind(event.album, member).first();
                if (!active && !['dissolved','left'].includes(event.state)) return new Response(null, { status: 204 });
                const hint = JSON.stringify(event);
                for (const socket of sockets) {
                    const attachment = socket.deserializeAttachment();
                    const { expires } = attachment;
                    try {
                        if (expires <= Date.now() || (this.socketAllowed && !await this.socketAllowed(member,attachment))) socket.close(1008,'Reconnect');
                        else socket.send(hint);
                    } catch { /* A disconnected peer cannot block the rest of the album. */ }
                }
            }
            return new Response(null, { status: 204 });
        }
        const member = request.headers.get('X-Member');
        if (!member || request.headers.get('Upgrade')?.toLowerCase() !== 'websocket')
            return new Response(null, { status: 400 });
        if (this.ctx.getWebSockets(member).length >= 8) return new Response(null, { status: 429 });
        const [client, socket] = Object.values(new WebSocketPair());
        this.ctx.acceptWebSocket(socket, [member]);
        socket.serializeAttachment({ member, siteEpoch:request.headers.get('X-Site-Epoch') || '', expires: Date.now() + 300_000 });
        socket.send('{"type":"ready"}');
        return new Response(null, { status: 101, webSocket: client });
    }

    webSocketMessage(socket) { socket.close(1008, 'Read only'); }
    webSocketClose(socket) { socket.close(); }
}
