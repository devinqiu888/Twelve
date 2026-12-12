import { observeActivity } from '../Statistics/activity.js';
import { deleteFromAlbum } from './albumDeletion.js';
import { membershipETag } from './membership.js';
import { administer } from './albumAuthority.js';
import { approveDevice, enable, myEnvelope, policy, requestDevice, validID } from './albumEncryption.js';
import { storageSettings, setStorage } from './albumSettings.js';
import { previewInvitation, applyToAlbum, myApplications, members, changeMembers } from './membership.js';
import { downloadSettings } from '../downloadLimits.js';
import { memberInbox, publishAlbum } from '../albumEvents.js';
import { workerAuth } from './workerIdentity.js';
import { getInstance, claimInstance, editInstance, instanceName } from './instance.js';
import { Hono } from 'hono';
import { httpError } from '../errors.js';
import { serverInfo, invitationBase } from './serverInfo.js';
import {
    albums,
    create,
    download,
    invite,
    workerItems,
    join,
    requireMember,
    upload,
} from './albumService.js';

export const friendAlbumRoutes = new Hono();
const api = friendAlbumRoutes;
export async function discovery(c) {
    const info = serverInfo(c.env);
    return c.json({ ...info, name: await instanceName(c.env.CLOUDSTORAGE_DB, info.name), ...workerAuth(c.env).discovery });
}
api.get('/server-info', c => discovery(c));
api.use('*', async (c, next) => {
    c.header('Cache-Control', 'no-store');
    const auth = workerAuth(c.env);
    c.set('instanceEnv', { ...c.env, INSTANCE_ACCOUNTS: auth.accounts });
    const member = await auth.verify(c.req.header('Authorization'));
    c.set('member', member);
    await next();
});
api.use('*', async (c, next) => {
    const member = c.get('member');
    await c.env.checkSiteMember?.(member);
    await next();
    if (c.res.ok) c.env.observeSiteMember?.(member);
    if (c.res.ok && !/\/(?:events|instance|instance\/claim)\/?$/.test(c.req.path))
        observeActivity(c, 'session', member);
});
api.get('/instance', async c => c.json(await getInstance(c.get('instanceEnv'), c.get('member'))));
api.patch('/instance', async c => c.json(await editInstance(c.get('instanceEnv'), c.get('member'), await c.req.json())));
api.post('/instance/claim', async c => c.json(await claimInstance(c.get('instanceEnv'), c.get('member'), await c.req.json())));
api.get('/', async (c) => c.json(await albums(c.env.CLOUDSTORAGE_DB, c.get('member'), true)));
api.post('/', async (c) => c.json(await create(c.env.CLOUDSTORAGE_DB, c.get('member'), await c.req.json(), false, null, true)));
api.post('/encrypted', async c => {
    const body = await c.req.json();
    if (!validID(body.keyID)) throw httpError(400,'INVALID_ENCRYPTION','需要有效的密钥指纹');
    return c.json(await create(c.env.CLOUDSTORAGE_DB,c.get('member'),body,false,body.keyID,true));
});
api.post('/join', async c => {
    const result = await join(c.env.CLOUDSTORAGE_DB, c.get('member'), (await c.req.json()).invitation, true);
    publishAlbum(c, result.id, 'members');
    return c.json(result);
});
api.post('/invitation', async c => c.json(await previewInvitation(c.env.CLOUDSTORAGE_DB,c.get('member'),(await c.req.json()).invitation)));
api.get('/applications', async c => c.json(await myApplications(c.env.CLOUDSTORAGE_DB,c.get('member'))));
api.post('/applications', async c => {
    const result = await applyToAlbum(c.env.CLOUDSTORAGE_DB,c.get('member'),await c.req.json());
    publishAlbum(c, result.id, 'members');
    return c.json(result);
});
api.get('/events', async c => {
    const member = c.get('member'), room = memberInbox(c.env, member);
    if (!room || c.req.header('Upgrade')?.toLowerCase() !== 'websocket') return c.json({code:'NO_SOCKET'},426);
    return room.fetch('https://room/subscribe', { headers: { Upgrade:'websocket', 'X-Member':member,...(c.env.SELFHOST_SITE_EPOCH ? {'X-Site-Epoch':c.env.SELFHOST_SITE_EPOCH} : {}) } });
});
api.post('/:album/items/:item/:component', async (c) =>
    c.json(await download(c.env, c.get('member'), c.req.param('album'), c.req.param('item'), c.req.param('component'))),
);
const deleteOperation = state => async c => {
    const { receipt, recipients } = await deleteFromAlbum(c.env.CLOUDSTORAGE_DB, c.get('member'),
        c.req.raw, c.req.param('album'), state, c.req.param('photo') ?? null,
        c.env.FRIEND_ALBUM_DELETION_WRITES === 'enabled');
    if (recipients.length) publishAlbum(c, receipt.albumID, state === 'deleted' ? 'photo' : 'members',
        receipt.photoID, { recipients, revision: receipt.revision, state });
    return c.json(receipt);
};
api.delete('/:album', deleteOperation('dissolved'));
api.delete('/:album/photos/:photo', deleteOperation('deleted'));
api.delete('/:album/members/me', deleteOperation('left'));
api.use('/:album/*', async (c, next) => {
    c.set('album', await requireMember(c.env.CLOUDSTORAGE_DB, c.get('member'), c.req.param('album')));
    await next();
});
api.post('/:album/authority', async c => {
    const auth = workerAuth(c.env);
    return c.json(await administer(c.env.CLOUDSTORAGE_DB,c.get('album'),c.get('member'),await c.req.json(),auth.accounts ? auth.verify : null));
});
api.get('/:album/encryption', async c => c.json(await policy(c.env.CLOUDSTORAGE_DB,c.req.param('album'))));
api.post('/:album/encryption', async c => {
    const result = await enable(c.env.CLOUDSTORAGE_DB,c.get('album'),c.get('member'),(await c.req.json()).keyID);
    publishAlbum(c,c.req.param('album'),'members');
    return c.json(result);
});
api.post('/:album/key-request', async c => c.json(await requestDevice(c.env.CLOUDSTORAGE_DB,c.get('album'),c.get('member'),(await c.req.json()).publicKey)));
api.get('/:album/key-request', async c => c.json(await myEnvelope(c.env.CLOUDSTORAGE_DB,c.get('album'),c.get('member'))));
api.post('/:album/key-approval', async c => c.json(await approveDevice(c.env.CLOUDSTORAGE_DB,c.get('album'),c.get('member'),await c.req.json())));
api.get('/:album/storage', async c => c.json(await storageSettings(c.env.CLOUDSTORAGE_DB,c.get('album'),c.get('member'))));
api.patch('/:album/storage', async c => c.json(await setStorage(c.env.CLOUDSTORAGE_DB,c.get('album'),c.get('member'),await c.req.json())));
api.get('/:album/download-settings', async c => c.json(await downloadSettings(c.env.CLOUDSTORAGE_DB, c.get('album'), c.get('member'))));
api.patch('/:album/download-settings', async c => c.json(await downloadSettings(c.env.CLOUDSTORAGE_DB, c.get('album'), c.get('member'), await c.req.json())));
api.get('/:album/members/me', c => {
    const album = c.get('album');
    const etag = membershipETag(album.generation);
    c.header('ETag', etag);
    return c.json({ memberID: album.generation, membershipETag: etag, revision: album.revision,
        canDeletePhotos: !!album.canDeletePhotos });
});
api.get('/:album/members', async c => c.json(await members(c.env.CLOUDSTORAGE_DB,c.get('album'),c.get('member'))));
api.post('/:album/members', async c => {
    const result = await changeMembers(c.env.CLOUDSTORAGE_DB,c.get('album'),c.get('member'),await c.req.json());
    publishAlbum(c, c.req.param('album'), 'members');
    return c.json(result);
});
api.get('/:album/invite', async (c) =>
    c.json(await invite(c.env.CLOUDSTORAGE_DB, c.get('album'), c.get('member'), false, invitationBase(c.env))),
);
api.post('/:album/invite', async (c) =>
    c.json(await invite(c.env.CLOUDSTORAGE_DB, c.get('album'), c.get('member'), true, invitationBase(c.env))),
);
api.get('/:album/items', async (c) =>
    c.json(await workerItems(c.env.CLOUDSTORAGE_DB, c.req.param('album'), c.req.query('after'), c.get('member'))),
);
api.get('/:album/items/:item', async c => {
    const row = await c.env.CLOUDSTORAGE_DB.prepare(
        "SELECT id,kind,created,manifest FROM friend_album_media WHERE album_id=? AND id=? AND state='ready'"
    ).bind(c.req.param('album'),c.req.param('item')).first();
    if (!row) return c.json({code:'ITEM_NOT_FOUND'},404);
    return c.json({id:row.id,kind:row.kind,added:row.created,components:JSON.parse(row.manifest)});
});
api.post('/:album/uploads', async (c) =>
    c.json(await upload(c.env, c.get('member'), c.req.param('album'), await c.req.json())),
);
