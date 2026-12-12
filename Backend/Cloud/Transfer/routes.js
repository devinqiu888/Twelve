import { observeActivity } from '../Statistics/activity.js';
import { Hono } from 'hono';
import { workerTransferRow, putPart, status, finish, readComponent } from './transfers.js';
import { handleError } from '../workerError.js';
import { publishAlbum } from '../albumEvents.js';

export const friendTransferRoutes = new Hono();
const api = friendTransferRoutes;
const observed = (c, response) => {
    if (response.ok) observeActivity(c, 'transfer', c.get('transferToken').sub);
    return response;
};
api.onError((err, c) => handleError(c, err));
const row = (c, action) =>
    workerTransferRow(c.env, c.get('transferToken'), c.req.param('album'), c.req.param('item'), action, c.req.param('component'));
api.get('/:album/:item/status', async (c) =>
    c.json(await status(c.env.CLOUDSTORAGE_DB, await row(c, 'friend-upload'))),
);
api.put('/:album/:item/:component/parts/:number', async (c) => {
    await putPart(
        c.env,
        await row(c, 'friend-upload'),
        c.req.param('component'),
        Number(c.req.param('number')),
        c.req.raw,
    );
    return observed(c, c.json({ ok: true }));
});
api.post('/:album/:item/complete', async (c) => {
    const media = await row(c, 'friend-upload');
    if (await finish(c.env, media, c.get('transferToken'))) publishAlbum(c, media.album_id, 'photo', media.id);
    return observed(c, c.json({ ok: true }));
});
api.get('/:album/:item/files/:component', async (c) =>
    observed(c, await readComponent(
        c.env,
        await row(c, 'friend-download'),
        c.req.param('component'),
        c.get('transferToken'),
        c.req.header('Range'),
        promise => c.executionCtx.waitUntil(promise),
    )),
);
