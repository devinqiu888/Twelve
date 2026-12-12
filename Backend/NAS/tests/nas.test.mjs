import { approveTestMember } from './verify-membership.mjs';
import { legacyInstance } from './legacy-instance.mjs';
import assert from 'node:assert/strict';
import test from 'node:test';
import { createHash, randomBytes, randomUUID } from 'node:crypto';
import { mkdtemp, readFile, rm } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { DatabaseSync } from 'node:sqlite';
import { once } from 'node:events';
import { createNASServer } from '../server.mjs';

const publicOrigin = 'https://albums.example.net';
async function start(config) {
    legacyInstance(config.dataDir);
    const nas = await createNASServer(config);
    nas.server.listen(0, '127.0.0.1');
    await once(nas.server, 'listening');
    return { base: 'http://127.0.0.1:' + nas.server.address().port, close: nas.close };
}
function part(filename, data) {
    return { filename, size: data.length, sha256: createHash('sha256').update(data).digest('hex') };
}
const device = () => randomBytes(32).toString('hex');

test('NAS HTTP, memberships, multipart originals, retries, ranges and persistence across restarts', async t => {
    const dataDir = await mkdtemp(join(tmpdir(), 'friend-nas-'));
    const config = { publicOrigin, dataDir, mode: 'device', appleAppID: 'ABCDEFGHIJ.org.example.album' };
    let nas = await start(config);
    t.after(async () => { await nas.close(); await rm(dataDir, { recursive: true, force: true }); });
    async function restart() { await nas.close(); nas = await start(config); }
    const owner = device(), friend = device(), outsider = device();
    function call(path, token, method='GET', body, headers={}) {
        if (token) headers.Authorization = 'Bearer ' + token;
        if (body && !Buffer.isBuffer(body)) { headers['Content-Type'] = 'application/json'; body = JSON.stringify(body); }
        return fetch(nas.base + path, { method, body, headers });
    }
    async function json(promise, status=200) {
        const res = await promise, data = await res.json();
        assert.equal(res.status, status, JSON.stringify(data));
        return data;
    }

    for (const path of ['/', '/friend-albums/connect']) {
        const page = await call(path, undefined, 'GET', undefined, { 'X-Forwarded-Host': 'untrusted.example' });
        assert.equal(page.status, 200);
        const html = await page.text();
        assert.match(html, /<svg /);
        assert.ok(!html.includes('untrusted.example'));
        const link = new URL(/href="(friendalbum:\/\/connect[^"]+)"/.exec(html)[1]);
        assert.deepEqual([...link.searchParams], [['server', publicOrigin + '/friend-albums']]);
    }
    assert.deepEqual(await json(call('/friend-albums/server-info')), { service:'friend-album',version:1,name:'我的 NAS 相册',storage:'NAS 本地磁盘',
        capabilities: { dissolveAlbum: true, deletePhoto: true, leaveAlbum: true },
        transferBaseURL: publicOrigin + '/friend-album-files', invitationBaseURL:publicOrigin+'/a' });
    assert.equal((await json(call('/friend-album-files/server-info'))).service,'friend-album-transfer');
    assert.match((await json(call('/.well-known/apple-app-site-association'))).applinks.details[0].appIDs[0], /org.example.album$/);
    await assert.rejects(createNASServer(config), /locked|busy/i);
    await json(call('/friend-albums'), 401);
    const album = await json(call('/friend-albums', owner, 'POST', { id: randomUUID(), title:'NAS 相册' }));
    const api = '/friend-albums/' + album.id;
    assert.equal((await json(call('/friend-albums', owner)))[0].id, album.id);
    await json(call(api + '/items', outsider), 404);
    const invite = (await json(call(api+'/invite',owner))).url;
    const page = await call(new URL(invite).pathname + '?url=https://ignored.example', undefined, 'GET', undefined,
        { 'X-Forwarded-Host':'ignored.example' });
    assert.equal(page.status, 200);
    const html = await page.text();
    const native = new URL(/<a href="([^"]+)">在 拾贰 中打开<\/a>/.exec(html)[1]);
    assert.equal(native.protocol,'friendalbum:');
    assert.equal(native.hostname,'join');
    assert.deepEqual([...native.searchParams], [['url', invite]]);
    assert.equal(new URL(native.searchParams.get('url')).origin, publicOrigin);
    assert.ok(html.includes('<dd>' + publicOrigin + '</dd>'));
    assert.ok(html.includes('<dd>' + invite + '</dd>'));
    assert.ok(!html.includes('ignored.example'));
    const invitation = invite.split('/').at(-1);
    const memberID = await approveTestMember(
        (path,who,method,body,status) => json(call('/friend-albums'+path,who,method,body),status),
        '/'+album.id,invitation,owner,friend,outsider);
    await json(call(api+'/invite',friend,'POST'),403);
    await json(call(api+'/invite',owner,'POST'));
    await json(call('/friend-albums/join',outsider,'POST',{ invitation }),404);

    const fixture = process.env.FRIEND_ALBUM_FIXTURE;
    const still = fixture ? await readFile(join(fixture,'IMG_1853.HEIC')) : randomBytes(64000);
    const movie = fixture ? await readFile(join(fixture,'IMG_1853.mov')) : randomBytes(8*1024**2+21000);
    const thumb = Buffer.from('thumbnail');
    const id = randomUUID(), transfer = '/friend-album-files/'+album.id+'/'+id;
    const manifest = { id, kind:'livePhoto', components:{
        original:part('IMG_1853.HEIC',still), paired:part('IMG_1853.mov',movie), thumbnail:part('preview.jpg',thumb)
    } };
    const session = await json(call(api+'/uploads',friend,'POST',manifest));
    const put = (name, n, bytes) => json(call(transfer+'/'+name+'/parts/'+n, session.token, 'PUT', bytes));
    await json(call(transfer+'/status',owner),401);
    await json(call(transfer.replace(id,randomUUID())+'/status',session.token),403);
    await json(call(transfer+'/original/parts/1',session.token,'PUT',Buffer.alloc(1)),400);
    await put('original',1,still);
    await json(call(transfer+'/complete',session.token,'POST'),409);
    assert.deepEqual((await json(call(api+'/items',owner))).items,[]);
    await restart();
    assert.equal((await json(call(api+'/uploads',friend,'POST',manifest))).ready,false);
    const progress = await json(call(transfer+'/status',session.token));
    assert.deepEqual(progress.parts.original,[1]);
    for (let i=0; i<movie.length; i+=progress.partSize)
        await put('paired', 1+i/progress.partSize, movie.subarray(i,i+progress.partSize));
    await put('thumbnail',1,Buffer.alloc(thumb.length));
    await json(call(transfer+'/complete',session.token,'POST'),422);
    await put('thumbnail',1,thumb);
    await Promise.all([1,2].map(() => json(call(transfer+'/complete',session.token,'POST'))));
    await restart();
    assert.deepEqual((await json(call(api+'/items',friend))).items[0].components,manifest.components);
    assert.equal((await json(call(api+'/uploads',friend,'POST',manifest))).ready,true);
    for (const [name, bytes] of Object.entries({ original:still,paired:movie,thumbnail:thumb })) {
        const grant = await json(call(api+'/items/'+id+'/'+name,owner,'POST'));
        const path = transfer+'/files/'+name;
        assert.deepEqual(Buffer.from(await (await call(path, grant.token)).arrayBuffer()), bytes);
        assert.deepEqual(await readFile(join(dataDir,'media',album.id,id,name)),bytes);
        const ranged = await call(path,grant.token,'GET',undefined,{ Range:'bytes=-3' });
        assert.equal(ranged.status,206);
        assert.equal(ranged.headers.get('cache-control'),'private, no-store');
        assert.deepEqual(Buffer.from(await ranged.arrayBuffer()),bytes.subarray(-3));
        assert.equal((await call(path,grant.token,'GET',undefined,{ Range:'bytes='+bytes.length+'-' })).status,416);
        await json(call(transfer+'/files/'+(name==='original'?'thumbnail':'original'),grant.token),403);
        await json(call(path,session.token),403);
    }

    for (const kind of ['photo','video']) {
        const mediaID = randomUUID();
        const bytes = randomBytes(2048);
        const item = { id:mediaID,kind,components:{original:part(kind==='video'?'v.mp4':'p.jpg',bytes)} };
        const grant = await json(call(api+'/uploads',owner,'POST',item));
        const path = '/friend-album-files/'+album.id+'/'+mediaID;
        await json(call(path+'/original/parts/1',grant.token,'PUT',bytes));
        await json(call(path+'/complete',grant.token,'POST'));
        const download = await json(call(api+'/items/'+mediaID+'/original',friend,'POST'));
        assert.deepEqual(Buffer.from(await (await call(path+'/files/original',download.token)).arrayBuffer()),bytes);
    }
    assert.equal((await json(call(api+'/items',friend))).items.length,3);

    const abandoned = { ...manifest, id:randomUUID() };
    const grant = await json(call(api+'/uploads',friend,'POST',abandoned));
    await json(call('/friend-album-files/'+album.id+'/'+abandoned.id+'/original/parts/1',grant.token,'PUT',still));
    await nas.close();
    const sql = new DatabaseSync(join(dataDir,'albums.sqlite'));
    sql.prepare("UPDATE friend_album_media SET created=0 WHERE id=?").run(abandoned.id);
    sql.close();
    nas = await start(config);
    await t.test('expired partial upload cleanup', async () => {
        const cutoff = Date.now()+3000;
        while (true) {
            const sql = new DatabaseSync(join(dataDir,'albums.sqlite'),{readOnly:true});
            const row = sql.prepare('SELECT id FROM friend_album_media WHERE id=?').get(abandoned.id);
            sql.close();
            if (!row) break;
            assert.ok(Date.now()<cutoff,'Expired upload not swept');
            await new Promise(resolve => setTimeout(resolve,20));
        }
        await assert.rejects(readFile(join(dataDir,'media',album.id,abandoned.id,'.parts','original.1')), {code:'ENOENT'});
    });
    const lastTicket = await json(call(api+'/items/'+id+'/original',friend,'POST'));
    await json(call(api+'/members',owner,'POST',{action:'access',id:memberID,access:'view'}));
    await json(call(transfer+'/files/original',lastTicket.token),403);
    await json(call(api+'/members',owner,'POST',{action:'access',id:memberID,access:'contribute'}));
    await json(call(api+'/members',owner,'POST',{action:'remove',id:memberID}));
    await json(call(transfer+'/files/original',lastTicket.token),403);
    await json(call(api+'/items',friend),404);
    const old = new URL((await json(call(api+'/invite',owner))).url).pathname.split('/').at(-1);
    assert.equal((await json(call('/friend-albums/applications',friend,'POST',{invitation:old,name:'小陈'}))).status,'removed');
    const current = new URL((await json(call(api+'/invite',owner,'POST'))).url).pathname.split('/').at(-1);
    await json(call(api+'/members',owner,'POST',{action:'mode',mode:'paused'}));
    await json(call('/friend-albums/applications',friend,'POST',{invitation:current,name:'小陈'}),403);
    await json(call(api+'/members',owner,'POST',{action:'mode',mode:'link'}));
    await json(call('/friend-albums/join',friend,'POST',{invitation:current}));
    await json(call(transfer+'/files/original',lastTicket.token),403);

});

test('external authentication is enforced before membership lookup', async t => {
    const dataDir = await mkdtemp(join(tmpdir(),'friend-nas-auth-'));
    t.after(() => rm(dataDir,{ recursive:true, force:true }));
    await assert.rejects(createNASServer({ dataDir,publicOrigin,mode:'selfhosted' }),/AUTH_ORIGIN/);
    for (const mode of ['feedmebro','selfhosted']) {
        const authOrigin = 'https://accounts.example.com';
        const verifyIdentity = async header => {
            if (header === 'Bearer owner-session') return 'account-42';
            throw Object.assign(new Error('Login required'),{status:401,code:'AUTH_REQUIRED'});
        };
        const nas = await start({ dataDir,publicOrigin,mode,authOrigin,verifyIdentity });
        try {
            const directory = await (await fetch(nas.base+'/friend-albums/server-info')).json();
            assert.equal(directory.authentication,mode==='feedmebro'?'feedmebro-v1':'album-account-v1');
            assert.equal(directory.authenticationBaseURL,mode==='selfhosted'?authOrigin:undefined);
            const api = nas.base+'/friend-albums';
            assert.equal((await fetch(api,{headers:{Authorization:'Bearer '+device()}})).status,401);
            assert.equal((await fetch(api,{headers:{Authorization:'Bearer owner-session'}})).status,200);
        } finally { await nas.close(); }
    }
});
