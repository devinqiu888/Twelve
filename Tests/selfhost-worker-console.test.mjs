import test from 'node:test';
import assert from 'node:assert/strict';
import {randomBytes,randomUUID} from 'node:crypto';
import {readFile} from 'node:fs/promises';
import {build} from 'esbuild';
import {Miniflare} from 'miniflare';

test('standalone Workers console controls open and invited access, files, members and revocation',async t=>{
    const source=process.env.TWELVE_SELFHOST_BUNDLE?await readFile(process.env.TWELVE_SELFHOST_BUNDLE,'utf8'):
        (await build({entryPoints:['Backend/Cloud/SelfHosted/worker.js'],bundle:true,platform:'browser',format:'esm',write:false})).outputFiles[0].text;
    const origin='https://albums.invalid',admin='https://console.invalid',files='https://files.invalid',secret=randomBytes(32).toString('hex');
    const mf=new Miniflare({modules:true,script:source,compatibilityDate:'2026-06-02',d1Databases:['CLOUDSTORAGE_DB'],
        durableObjects:{ALBUM_EVENTS:{className:'AlbumEventRoom',useSQLite:true}},r2Buckets:['CLOUDSTORAGE_BUCKET'],
        bindings:{ADMIN_ORIGIN:admin,ADMIN_PASSWORD:secret,SELFHOST_CONSOLE:'enabled',FRIEND_ALBUM_PUBLIC_ORIGIN:origin,
            FRIEND_ALBUM_AUTH_MODE:'device',FRIEND_ALBUM_TRANSFER_BASE_URL:files+'/friend-albums',FRIEND_ALBUM_INVITATION_BASE_URL:origin+'/a',
            CLOUDSTORAGE_TRANSFER_SECRET:randomBytes(32).toString('hex')}});
    t.after(()=>mf.dispose());
    const db=await mf.getD1Database('CLOUDSTORAGE_DB');
    for(const file of ['Backend/Cloud/schema.sql','Backend/Cloud/Statistics/schema.sql','Deploy/Cloud/SelfHosted/console.sql']){
        const sql=await readFile(file,'utf8');
        await db.batch(sql.split(';').map(s=>s.trim()).filter(Boolean).map(s=>db.prepare(s)));
    }
    let cookie='';
    const form=(path,data,from=admin)=>mf.dispatchFetch(admin+path,{method:'POST',redirect:'manual',headers:{cookie,origin:from},body:new URLSearchParams(data)});
    const page=async path=>{const r=await mf.dispatchFetch(admin+path,{headers:{cookie}});assert.equal(r.status,200);return r.text();};
    const bearer='Bearer '+randomBytes(32).toString('hex'), album=randomUUID(),item=randomUUID();
    const api=(path,connection='',body)=>mf.dispatchFetch(origin+'/friend-albums'+path,{method:body?'POST':'GET',
        headers:{Authorization:bearer,'Content-Type':'application/json','X-Twelve-Connection':connection},body:body&&JSON.stringify(body)});
    const filesRequest=(token)=>mf.dispatchFetch(files+'/friend-albums/'+album+'/'+item+'/status',{headers:{Authorization:'Bearer '+token}});
    assert.equal((await mf.dispatchFetch(admin+'/invites')).status,403);
    assert.equal((await mf.dispatchFetch(origin+'/invites')).status,404);
    assert.equal((await form('/login',{password:secret},'https://elsewhere.invalid')).status,403);
    const login=await form('/login',{password:secret});assert.equal(login.status,303);cookie=login.headers.get('Set-Cookie').split(';')[0];
    assert.match(await page('/invites'),/当前无需连接邀请码/);
    assert.equal((await (await api('/server-info')).json()).connectionPassword,undefined);
    assert.equal((await api('')).status,200);
    assert.equal((await api('','',{id:album,title:'自建相册'})).status,200);
    assert.match(await page('/records/albums'),/自建相册/);
    assert.equal((await form('/invites/policy',{enabled:'1'})).status,303);
    assert.equal((await (await api('/server-info')).json()).connectionPassword,1);
    assert.equal((await api('')).status,403);
    const code=/<code>([A-Z2-9]{5})<\/code>/.exec(await (await form('/invites/issue',{maxUses:'2',days:'2'})).text())[1];
    const redeem=async()=>{
        const response=await api('/connection','',{password:code});
        return {status:response.status,body:await response.json()};
    };
    const attempts=await Promise.all([redeem(),redeem(),redeem()]);
    assert.deepEqual(attempts.map(r=>r.status).sort(),[200,200,403]);
    const valid=attempts.filter(r=>r.status===200).map(r=>r.body.token);
    assert.equal(new Set(valid).size,2);
    assert.match(await page('/invites'),/已用 2 \/ 2/);
    const {token}=attempts.find(r=>r.status===200).body;
    assert.match(token,/^\d{13}\.[0-9a-f]{40}\.[0-9a-f]{64}$/);
    assert.equal((await api('',token)).status,200);
    const {token:ticket}=await (await api('/'+album+'/uploads',token,{id:item,kind:'photo',components:{
        original:{size:1,filename:'a.jpg',sha256:'a'.repeat(64)}}})).json();
    assert.ok(ticket);
    assert.equal((await filesRequest(ticket)).status,200);
    const {owner}=await db.prepare('SELECT owner FROM friend_albums WHERE id=?').bind(album).first();
    assert.equal((await form('/identities',{member:owner,paused:'1'})).status,303);
    assert.equal((await api('',token)).status,403);
    assert.equal((await filesRequest(ticket)).status,403);
    assert.equal((await form('/identities',{member:owner,paused:'0'})).status,303);
    assert.equal((await filesRequest(ticket)).status,200);
    assert.match(await page('/manage/album?id='+album),/保存相册设置/);
    assert.match(await page('/statistics'),/重新扫描存储/);
    const {id}=await db.prepare('SELECT id FROM site_invites WHERE used IS NOT NULL').first();
    assert.equal((await form('/invites/revoke',{id})).status,303);
    assert.equal((await api('',valid[1])).status,403);
    assert.equal((await api('',token)).status,403);
    assert.equal((await filesRequest(ticket)).status,401);
    assert.equal((await form('/invites/policy',{enabled:'0'})).status,303);
    assert.equal((await api('')).status,200);
    assert.equal((await form('/logout',{})).status,303);
    assert.equal((await mf.dispatchFetch(admin+'/invites',{headers:{cookie}})).status,403);
});
