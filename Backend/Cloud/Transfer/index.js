import { Hono } from 'hono';
import { friendTransferRoutes } from './routes.js';
import { transferTokenMiddleware } from './transferToken.js';
import { cleanupFriendUploads } from './transfers.js';
import { handleError } from '../workerError.js';

const app = new Hono();
app.get('/friend-albums/server-info', c => c.json({ service: 'friend-album-transfer', version: 1 }));
app.use('/friend-albums/*', transferTokenMiddleware);
app.route('/friend-albums', friendTransferRoutes);
app.onError((error, c) => handleError(c, error));
export default {
    fetch: (request, env, ctx) => app.fetch(request, env, ctx),
    scheduled(event, env, ctx) {
        ctx.waitUntil(cleanupFriendUploads(env));
    },
};
