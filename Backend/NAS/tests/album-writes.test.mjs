import assert from 'node:assert/strict';
import { createHash, randomBytes, randomUUID } from 'node:crypto';
import { once } from 'node:events';
import { mkdir, mkdtemp, rm, stat, writeFile } from 'node:fs/promises';
import { request } from 'node:http';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { DatabaseSync } from 'node:sqlite';
import test from 'node:test';
import { signTransferSession } from '../../Cloud/transferSession.js';
import { legacyInstance } from './legacy-instance.mjs';
import { createNASServer } from '../server.mjs';
import { openAlbumDatabase } from '../database.mjs';
import { operations, transaction } from '../operations.mjs';
import { albumWrites } from '../album-writes.mjs';
import { createDiskMedia } from '../disk-media.mjs';

const api = '/friend-albums';
const device = () => randomBytes(32).toString('hex');
const identity = credential => createHash('sha256').update(credential).digest('hex');

test('NAS album writes, membership generations, transfer ordering and durable receipts', async t => {
    const dataDir = await mkdtemp(join(tmpdir(), 'pp-writes-'));
    legacyInstance(dataDir);
    const legacy = new DatabaseSync(join(dataDir, 'albums.sqlite'));
    legacy.exec(`CREATE TABLE nas_lifecycle (
        id TEXT PRIMARY KEY, version INTEGER NOT NULL DEFAULT 0, epoch INTEGER NOT NULL DEFAULT 0,
        until_ms INTEGER NOT NULL DEFAULT 0
    )`);
    legacy.close();
    let nas, base, stream;
    t.after(async () => { stream?.destroy(); await nas?.close(); await rm(dataDir, { recursive: true, force: true }); });
    async function start() {
        nas = await createNASServer({ dataDir, publicOrigin: 'https://photos.example', mode: 'device' });
        nas.server.listen(0, '127.0.0.1');
        await once(nas.server, 'listening');
        base = 'http://127.0.0.1:' + nas.server.address().port;
    }
    function sql(fn) {
        const db = new DatabaseSync(join(dataDir, 'albums.sqlite'));
        try { return fn(db); } finally { db.close(); }
    }
    function call(path, credential, method = 'GET', body, headers = {}) {
        if (credential) headers = { ...headers, Authorization: 'Bearer ' + credential };
        if (body && !Buffer.isBuffer(body)) {
            headers = { ...headers, 'Content-Type': 'application/json' };
            body = JSON.stringify(body);
        }
        return fetch(base + path, { method, body, headers });
    }
    async function result(response, status = 200, code) {
        const res = await response;
        const json = await res.json();
        assert.equal(res.status, status, JSON.stringify(json));
        if (code) assert.equal(json.code, code);
        return json;
    }
    function remove(path, role, key = randomUUID(), etag) {
        const headers = { 'Idempotency-Key': key };
        if (etag !== undefined) headers['If-Match'] = etag;
        return call(path, role, 'DELETE', undefined, headers);
    }

    const owner = device(), member = device(), assistant = device(), outsider = device();
    const albumID = randomUUID(), album = api + '/' + albumID, self = album + '/members/me';
    await start();
    assert.deepEqual((await result(call(api + '/server-info'))).capabilities,
        { dissolveAlbum: true, deletePhoto: true, leaveAlbum: true });
    assert.equal((await result(call(api, owner, 'POST', { id: albumID, title: 'Fixture', joinMode: 'link' }))).canDeletePhotos, true);
    const invitation = (await result(call(album + '/invite', owner))).url.split('/').at(-1);
    const add = role => result(call(api + '/join', role, 'POST', { invitation }));
    const first = await add(member);
    await add(assistant);
    // Seed the same delegation record produced by the existing account-proof endpoint.
    sql(db => db.prepare('UPDATE friend_album_members SET assistant=1 WHERE album_id=? AND member=?').run(albumID, identity(assistant)));
    assert.equal((await result(call(self, assistant))).canDeletePhotos, true);
    const membership = await call(self, member);
    assert.equal(membership.headers.get('etag'), first.membershipETag);
    assert.equal(membership.headers.get('cache-control'), 'no-store');
    assert.equal((await result(membership)).canDeletePhotos, false);

    await result(remove(self, member), 428, 'PRECONDITION_REQUIRED');
    await result(remove(self, member, randomUUID(), 'W/' + first.membershipETag), 400, 'INVALID_REQUEST');
    await result(remove(self, member, randomUUID(), '"stale"'), 412, 'MEMBERSHIP_CHANGED');
    await result(remove(self, member, 'bad', first.membershipETag), 400, 'INVALID_REQUEST');
    await result(call(self, member, 'DELETE', {}, { 'Idempotency-Key': randomUUID(), 'If-Match': first.membershipETag }), 400, 'INVALID_REQUEST');
    const ownerBefore = await result(call(self, owner));
    const ownerETag = ownerBefore.membershipETag;
    const ownerLeaveKey = randomUUID();
    const manifestBefore = await result(call(album + '/items', owner));
    for (let attempt = 0; attempt < 2; attempt++)
        await result(remove(self, owner, ownerLeaveKey, ownerETag), 409, 'OWNER_CANNOT_LEAVE');
    assert.deepEqual(await result(call(self, owner)), ownerBefore);
    assert.deepEqual(await result(call(album + '/items', owner)), manifestBefore);
    assert.equal(sql(db => db.prepare('SELECT count(*) AS n FROM nas_write_receipts WHERE subject=? AND key=?')
        .get(identity(owner), ownerLeaveKey).n), 0);
    await result(remove(album, member), 403, 'OWNER_REQUIRED');
    await result(remove(album, null), 401);

    const bytes = randomBytes(12 * 1024 * 1024);
    async function upload(role, data, publish = true) {
        const id = randomUUID(), transfer = '/friend-album-files/' + albumID + '/' + id;
        const input = { id, kind: 'photo', components: { original: {
            filename: 'fixture.jpg', size: data.length, sha256: createHash('sha256').update(data).digest('hex')
        } } };
        const { token } = await result(call(album + '/uploads', role, 'POST', input));
        const partSize = 8 * 1024 * 1024;
        for (let offset = 0; offset < data.length; offset += partSize)
            await result(call(transfer + '/original/parts/' + (offset / partSize + 1), token, 'PUT', data.subarray(offset, offset + partSize)));
        if (publish) await result(call(transfer + '/complete', token, 'POST'));
        return { id, input, token, transfer, file: transfer + '/files/original', photo: album + '/photos/' + id };
    }

    const published = await upload(member, bytes);
    const pending = await upload(member, Buffer.from('unfinished'), false);
    const separate = await upload(assistant, Buffer.from('another photo'));
    const ticket = role => result(call(album + '/items/' + published.id + '/original', role, 'POST')).then(x => x.token);
    const memberTicket = await ticket(member);
    const ownerTicket = await ticket(owner);

    // Read headers before leaving and keep the recipient paused while committing the writes.
    stream = await new Promise((resolve, reject) => {
        request(base + published.file, { headers: { Authorization: 'Bearer ' + memberTicket } }, res => {
            res.pause();
            resolve(res);
        }).on('error', reject).end();
    });
    assert.equal(stream.statusCode, 200);
    const download = async () => {
        const hash = createHash('sha256');
        for await (const chunk of stream) hash.update(chunk);
        return hash.digest('hex');
    };

    const key = randomUUID();
    const [left, replay] = await Promise.all([1, 2].map(() => result(remove(self, member, key, first.membershipETag))));
    assert.deepEqual(left, { albumID, revision: left.revision, state: 'left', memberID: first.memberID });
    assert.deepEqual(replay, left);
    await result(remove(self, member, key, ownerETag), 409, 'IDEMPOTENCY_KEY_REUSED');
    assert.equal((await result(call(api, member))).length, 0);
    assert.ok((await result(call(album + '/items', owner))).items.some(item => item.id === published.id));
    await result(call(published.file, memberTicket), 403, 'MEMBERSHIP_CHANGED');
    await result(call(pending.transfer + '/complete', pending.token, 'POST'), 403, 'MEMBERSHIP_CHANGED');
    assert.ok(!(await result(call(album + '/items', owner))).items.some(item => item.id === pending.id));

    const second = await add(member);
    assert.notEqual(second.memberID, first.memberID);
    assert.notEqual(second.membershipETag, first.membershipETag);
    assert.ok(second.revision > left.revision);
    await result(remove(self, member, randomUUID(), first.membershipETag), 412, 'MEMBERSHIP_CHANGED');
    await result(call(published.file, memberTicket), 403, 'MEMBERSHIP_CHANGED');
    await result(remove(published.photo, member, key), 409, 'IDEMPOTENCY_KEY_REUSED');
    await result(remove(published.photo, member), 403, 'PHOTO_DELETE_FORBIDDEN');
    await result(remove(published.photo, outsider), 404, 'ALBUM_NOT_FOUND');

    const deleted = await result(remove(published.photo, assistant, key));
    assert.deepEqual(deleted, { albumID, revision: deleted.revision, state: 'deleted', photoID: published.id });
    assert.ok(deleted.revision > second.revision);
    assert.deepEqual(await result(remove(published.photo, assistant, key)), deleted);
    await result(remove(published.photo, assistant), 404, 'PHOTO_NOT_FOUND');
    await result(call(published.file, memberTicket), 403, 'MEMBERSHIP_CHANGED');
    await result(call(published.file, ownerTicket), 404, 'PHOTO_NOT_FOUND');
    await result(call(published.file, 'invalid'), 401, 'TRANSFER_UNAUTHORIZED');
    await result(call(album + '/uploads', member, 'POST', published.input), 409, 'ITEM_CONFLICT');
    const manifest = await result(call(album + '/items', owner));
    assert.equal(manifest.revision, deleted.revision);
    assert.deepEqual(manifest.items.map(item => item.id), [separate.id]);
    assert.equal((await result(call(api, owner)))[0].revision, deleted.revision);
    const beforeDissolve = (await result(call(album + '/items/' + separate.id + '/original', owner, 'POST'))).token;
    assert.equal((await result(remove(separate.photo, owner))).state, 'deleted');

    const dissolveKey = randomUUID();
    const dissolved = await result(remove(album, owner, dissolveKey));
    assert.deepEqual(dissolved, { albumID, revision: dissolved.revision, state: 'dissolved' });
    assert.ok(dissolved.revision > deleted.revision);
    await result(call(separate.file, 'invalid'), 401, 'TRANSFER_UNAUTHORIZED');
    await result(call(separate.file, beforeDissolve), 404, 'ALBUM_NOT_FOUND');
    const transferKey = sql(db => db.prepare("SELECT value FROM nas_settings WHERE name='transfer-key'").get().value);
    const { session_key: expired } = await signTransferSession({ CLOUDSTORAGE_TRANSFER_SECRET: transferKey },
        { album: albumID, item_id: separate.id, sub: identity(owner), grantID: 'owner', action: 'friend-download', component: 'original' }, -1);
    await result(call(separate.file, expired), 401, 'TRANSFER_UNAUTHORIZED');
    assert.deepEqual(await result(call(api, owner)), []);
    await result(call(album + '/items', owner), 404, 'ALBUM_NOT_FOUND');
    assert.equal(await download(), published.input.components.original.sha256);

    await nas.close();
    nas = null;
    // Force the persisted tombstone into a future grace period to prove the App flag independently denies restore.
    const adapter = openAlbumDatabase(dataDir);
    try {
        const ops = operations(adapter, dataDir, 'device', 50);
        assert.equal(ops.detail(albumID).app_final, 1);
        adapter.sqlite.prepare('UPDATE nas_lifecycle SET until_ms=? WHERE id=?').run(Date.now() + 60000, albumID);
        await assert.rejects(ops.change(albumID, 'restore', { version: 1, confirm: 'Fixture' }, 'test'), { code: 'STALE_ALBUM' });
        adapter.sqlite.prepare('UPDATE nas_lifecycle SET until_ms=1 WHERE id=?').run(albumID);
        await ops.purge();
    } finally { adapter.close(); }
    await assert.rejects(stat(join(dataDir, 'media', albumID)), { code: 'ENOENT' });

    await start();
    assert.deepEqual(await result(remove(album, owner, dissolveKey)), dissolved);
    assert.deepEqual(await result(remove(self, member, key, first.membershipETag)), left);
    assert.deepEqual(await result(remove(published.photo, assistant, key)), deleted);
    await result(remove(album, owner, randomUUID()), 404, 'ALBUM_NOT_FOUND');
    await result(call(api, owner, 'POST', { id: albumID, title: 'Replacement' }), 404, 'ALBUM_NOT_FOUND');
    sql(db => db.prepare('UPDATE nas_write_receipts SET expires=? WHERE subject=? AND key=?')
        .run(Date.now() - 1, identity(owner), dissolveKey));
    await result(remove(album, owner, dissolveKey), 404, 'ALBUM_NOT_FOUND');
});

test('NAS rejects publication when membership is revoked after assembly starts', async t => {
    const dataDir = await mkdtemp(join(tmpdir(), 'pp-publish-'));
    const adapter = openAlbumDatabase(dataDir);
    t.after(async () => { adapter.close(); await rm(dataDir, { recursive: true, force: true }); });
    const album = randomUUID(), photo = randomUUID(), grant = randomUUID();
    const ops = operations(adapter, dataDir, 'device', 50);
    const writes = albumWrites(adapter, ops, transaction);
    const media = createDiskMedia({ CLOUDSTORAGE_DB: adapter }, join(dataDir, 'media'), ops);
    const db = adapter.sqlite;
    const sample = Buffer.from('an in-flight original');
    const sha256 = createHash('sha256').update(sample).digest('hex');
    db.prepare('INSERT INTO friend_albums VALUES(?,?,?,?,?)').run(album, 'owner', 'Fixture', randomUUID(), Date.now());
    db.prepare('INSERT INTO friend_album_members(album_id,member) VALUES(?,?)').run(album, 'friend');
    db.prepare('INSERT INTO friend_album_applications VALUES(?,?,?,?,?,?,?,?)')
        .run(grant, album, 'friend', 'invitation', 'Friend', '', 'approved', Date.now());
    db.prepare('INSERT INTO friend_album_media VALUES(?,?,?,?,?,?,?,?)').run(album, photo, 'friend', 'photo',
        JSON.stringify({ original: { filename: 'fixture.jpg', size: sample.length, sha256 } }), sample.length, 'pending', Date.now());
    db.prepare('INSERT INTO friend_album_parts VALUES(?,?,?,?,?)').run(album, photo, 'original', 1, sha256);
    const parts = join(dataDir, 'media', album, photo, '.parts');
    await mkdir(parts, { recursive: true });
    await writeFile(join(parts, 'original.1'), sample);
    const claims = { action: 'friend-upload', album, item_id: photo, sub: 'friend', grantID: grant };
    let checks = 0;
    const path = '/friend-albums/' + album + '/members/me';
    await assert.rejects(media.handle('complete', claims, album, photo, ['complete'], null, null, () => {
        // Inject self-leave at the second ticket check, after the original has been assembled and synced.
        if (++checks === 2) {
            const headers = { 'idempotency-key': randomUUID(), 'if-match': writes.describe(album, 'friend').membershipETag };
            writes.write('friend', album, 'me', 'left', path, { method: 'DELETE', headers });
        }
    }), { status: 403, code: 'MEMBERSHIP_CHANGED' });
    assert.equal(checks, 2);
    assert.equal(db.prepare('SELECT state FROM friend_album_media WHERE album_id=? AND id=?').get(album, photo).state, 'pending');
    assert.equal(db.prepare('SELECT count(*) n FROM friend_album_media WHERE state=\'ready\'').get().n, 0);
});
