import test from 'node:test';
import assert from 'node:assert/strict';
import { randomUUID, randomBytes, createHash } from 'node:crypto';
import { open, mkdtemp, mkdir, readFile, rm } from 'node:fs/promises';
import { once } from 'node:events';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { DatabaseSync } from 'node:sqlite';
import { Miniflare } from 'miniflare';
import { build } from 'esbuild';
import { createNASServer } from '../Backend/NAS/server.mjs';
import { openAlbumDatabase } from '../Backend/NAS/database.mjs';
import { legacyInstance } from '../Backend/NAS/tests/legacy-instance.mjs';
import { acquireDownload } from '../Backend/Cloud/downloadLimits.js';

const root = new URL('../', import.meta.url);
const base = 'https://albums.example';
const pause = ms => new Promise(resolve => setTimeout(resolve, ms));
const size = 16 * 1024 ** 2;
const credentials = [randomBytes(32).toString('hex'), randomBytes(32).toString('hex')];
const members = credentials.map(key => createHash('sha256').update(key).digest('hex'));
const album = randomUUID(), id = randomUUID(), other = randomUUID();

async function nas(t) {
    const folder = await mkdtemp(join(tmpdir(),'album-download-streams-'));
    legacyInstance(folder);
    const {server,close} = await createNASServer({publicOrigin:base,dataDir:folder,mode:'device'});
    server.listen(0,'127.0.0.1');
    await once(server,'listening');
    const sqlite = new DatabaseSync(join(folder,'albums.sqlite'));
    t.after(async () => { sqlite.close(); await close(); await rm(folder,{recursive:true,force:true}); });
    const local = 'http://127.0.0.1:'+server.address().port;
    return {
        run:(sql,...args)=>sqlite.prepare(sql).run(...args),
        store:async (item,name,length) => {
            const dir=join(folder,'media',album,item);
            await mkdir(dir,{recursive:true});
            const file=await open(join(dir,name),'w');
            await file.truncate(length); await file.close();
        },
        api:(path,init)=>fetch(local+'/friend-albums'+path,init),
        get:(path,init)=>fetch(local+'/friend-album-files'+path,init)
    };
}
async function cloud(t) {
    async function worker(name) {
        const js=await build({entryPoints:[fileURLToPath(new URL('Backend/Cloud/'+name+'/index.js',root))],
            write:false,bundle:true,conditions:['workerd','browser'],format:'esm',platform:'browser'});
        return {name,modules:[{type:'ESModule',path:'index.mjs',contents:js.outputFiles[0].text}],
            compatibilityDate:'2024-09-23',bindings:{CLOUDSTORAGE_TRANSFER_SECRET:'test-download-limit'},
            r2Buckets:{CLOUDSTORAGE_BUCKET:'files'},d1Databases:{CLOUDSTORAGE_DB:'state'}};
    }
    const mf=new Miniflare({workers:await Promise.all(['Session','Transfer'].map(worker))});
    t.after(()=>mf.dispose());
    const db=await mf.getD1Database('CLOUDSTORAGE_DB','Session');
    const bucket=await mf.getR2Bucket('CLOUDSTORAGE_BUCKET','Transfer');
    const sql=await readFile(new URL('Backend/Cloud/schema.sql',root),'utf8');
    await db.batch(sql.split(';').map(s=>s.trim()).filter(Boolean).map(s=>db.prepare(s)));
    const auth=await mf.getWorker('Session'), transfer=await mf.getWorker('Transfer');
    return {
        run:(sql,...args)=>db.prepare(sql).bind(...args).run(),
        store:(item,name,n)=>bucket.put('friend-albums/'+album+'/'+item+'/'+name,Buffer.alloc(n)),
        api:(path,init)=>auth.fetch(base+'/friend-albums'+path,init),
        get:(path,init)=>transfer.fetch(base+'/friend-albums'+path,init)
    };
}

for (const [name,deploy] of [['NAS',nas],['Worker',cloud]]) test(name+' holds download slots across actual reads, pairs and cancellation',async t=>{
    const app=await deploy(t);
    const run=app.run;
    await run('INSERT INTO friend_albums(id,owner,title,invitation,created) VALUES(?,?,?,?,?)',album,members[0],'Downloads',randomUUID(),0);
    for (const member of members) await run('INSERT INTO friend_album_members(album_id,member) VALUES(?,?)',album,member);
    await run("INSERT INTO friend_album_applications VALUES(?,?,?,?,?,?,'approved',?)",randomUUID(),album,members[1],randomUUID(),'member','',0);
    for (const item of [id,other]) {
        const manifest={};
        for (const role of ['original','paired','thumbnail']) {
            const n=role==='thumbnail'?32:size;
            manifest[role]={size:n,filename:role,sha256:'a'.repeat(64)};
            await app.store(item,role,n);
        }
        await run("INSERT INTO friend_album_media VALUES(?,?,?,?,?,?,'ready',?)",album,item,members[0],'livePhoto',JSON.stringify(manifest),2*size+32,0);
    }
    const path='/'+album+'/download-settings';
    function api(path,actor,method='GET',body) {
        return app.api(path,{method,headers:{Authorization:'Bearer '+credentials[actor],'Content-Type':'application/json'},body:body&&JSON.stringify(body)});
    }
    const settings=async()=> (await api(path,0)).json();
    assert.deepEqual(await settings(),{albumLimit:4,memberLimit:2,activeItems:0,activeMembers:0});
    assert.equal((await api(path,1)).status,403);
    assert.equal((await api(path,0,'PATCH',{albumLimit:1,memberLimit:2})).status,400);
    assert.equal((await api(path,0,'PATCH',{albumLimit:1,memberLimit:1})).status,200);
    const ticket=async (item,role,actor)=> {
        const res=await api('/'+album+'/items/'+item+'/'+role,actor,'POST');
        assert.equal(res.status,200);
        const {token}=await res.json();
        return (range)=>app.get('/'+album+'/'+item+'/files/'+role,{headers:{Authorization:'Bearer '+token,...(range?{Range:range}:{})}});
    };
    // All grants predate admission; reusing a valid grant must still hit the stream cap.
    const [original,paired,thumbnail,ownOther,friendOther]=await Promise.all([
        ticket(id,'original',0),ticket(id,'paired',0),ticket(id,'thumbnail',1),ticket(other,'original',0),ticket(other,'original',1)
    ]);
    const held=[];
    try {
        for (const fetchFile of [original,paired]) {
            const res=await fetchFile(); assert.equal(res.status,200);
            held.push(res.body);
        }
        assert.equal((await settings()).activeItems,1);
        for (const blocked of [original,ownOther,friendOther]) {
            const response=await blocked();
            assert.equal(response.status,429);
            assert.equal(response.headers.get('Retry-After'),'2');
            assert.equal((await response.json()).code,'DOWNLOAD_BUSY');
        }
        const preview = await thumbnail();
        assert.equal(preview.headers.get('Cache-Control'), 'private, no-store');
        assert.equal(preview.headers.get('X-Content-Type-Options'), 'nosniff');
        assert.equal((await preview.arrayBuffer()).byteLength,32);
        await api(path,0,'PATCH',{albumLimit:2,memberLimit:1});
        assert.equal((await ownOther()).status,429);
        const allowed=await friendOther('bytes=0-31'); assert.equal(allowed.status,206);
        assert.equal(allowed.headers.get('Cache-Control'), 'private, no-store');
        assert.equal((await allowed.arrayBuffer()).byteLength,32);
    } finally { await Promise.all(held.map(body=>body.cancel())); }
    for(let tries=0;tries<40 && (await settings()).activeItems;tries++) await pause(100);
    assert.equal((await settings()).activeItems,0, 'cancelled bodies must release slots before TTL');
    assert.equal((await (await ownOther('bytes=0-7')).arrayBuffer()).byteLength,8);
    const tail = await ownOther('bytes='+(size-8)+'-'+(size+64));
    assert.equal(tail.status,206);
    assert.equal(tail.headers.get('Content-Range'),'bytes '+(size-8)+'-'+(size-1)+'/'+size);
    assert.equal((await tail.arrayBuffer()).byteLength,8);
    const unsatisfied = await ownOther('bytes='+size+'-');
    assert.equal(unsatisfied.status,416);
    assert.equal(unsatisfied.headers.get('Content-Range'),'bytes */'+size);
    await unsatisfied.arrayBuffer();

});

test('live leases renew on progress and orphan recovery cannot release a replacement', async t=>{
    const folder=await mkdtemp(join(tmpdir(),'album-expiry-'));
    const db=openAlbumDatabase(folder);
    t.after(async()=>{db.close();await rm(folder,{recursive:true,force:true});});
    t.mock.timers.enable({apis:['Date'],now:1000});
    const first=await acquireDownload(db,album,members[0],id,'original');
    t.mock.timers.tick(9000);
    await first.heartbeat();
    assert.equal(db.prepare('SELECT expires FROM friend_album_download_streams').first().expires,40000);
    t.mock.timers.tick(31000);
    const replacement=await acquireDownload(db,album,members[0],id,'original');
    await assert.rejects(first.heartbeat(),{code:'DOWNLOAD_EXPIRED'});
    await first.release();
    assert.equal(db.prepare('SELECT COUNT(*) AS n FROM friend_album_download_streams').first().n,1);
    await replacement.release();
});
