import { instanceName } from './instance.js';
export { AlbumEventRoom } from './AlbumEventRoom.js';
import { Hono } from 'hono';
import { friendAlbumRoutes } from './routes.js';
import { handleError } from '../workerError.js';
import { connectionPage, connectionHeaders } from '../../Connection/page.mjs';
import { invitationPage } from '../../NAS/invitation.mjs';
export function createSessionApp() {
    const app = new Hono();
    app.get('/a/:invitation', c => {
        const id = c.req.param('invitation');
        if (!/^[a-f\d]{8}(?:-[a-f\d]{4}){3}-[a-f\d]{12}$/i.test(id)) return c.notFound();
        const origin = c.env.FRIEND_ALBUM_PUBLIC_ORIGIN || new URL(c.req.url).origin;
        return new Response(invitationPage(origin, id), { headers: { ...connectionHeaders, 'Cache-Control': 'no-store' } });
    });
    app.get('/friend-albums/connect', async c => {
        if (c.env.FRIEND_ALBUM_CONNECTION_PAGE === 'disabled') return c.notFound();
        const api = (c.env.FRIEND_ALBUM_PUBLIC_ORIGIN || new URL(c.req.url).origin) + '/friend-albums';
        return new Response(connectionPage(api, await instanceName(c.env.CLOUDSTORAGE_DB, c.env.FRIEND_ALBUM_NAME || 'Twelve')), { headers: connectionHeaders });
    });
    app.route('/friend-albums', friendAlbumRoutes);
    app.onError((error, c) => handleError(c, error));
    return app;
}

export default createSessionApp();
