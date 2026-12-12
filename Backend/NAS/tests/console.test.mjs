import assert from 'node:assert/strict';
import test from 'node:test';
import { randomBytes,randomUUID,generateKeyPairSync,sign } from 'node:crypto';
import { request } from 'node:http';
import { mkdtemp,rm,stat,mkdir,writeFile } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { once } from 'node:events';
import { createNASServer } from '../server.mjs';
import { operations } from '../operations.mjs';
import { openAlbumDatabase } from '../database.mjs';

const origin='https://ops.example',publicOrigin='https://photos.example';
function privateCall(folder,path,data,headers={}) {
    return new Promise((resolve,reject)=>{
        const r=request({socketPath:join(folder,'ops-socket/admin.sock'),path,method:data?'POST':'GET',
            headers:{host:'ops.example',origin,'Content-Type':'application/json',...headers}},res=>{
                const chunks=[];res.on('data',c=>chunks.push(c));res.on('end',()=>resolve({status:res.statusCode,headers:res.headers,text:Buffer.concat(chunks).toString()}));
            });r.on('error',reject);r.end(data?JSON.stringify(data):undefined);
    });
}
test('private socket isolation, origin checks and persistent failure budget',async t=>{
    const folder=await mkdtemp(join(tmpdir(),'pp-private-'));
    let nas;t.after(async()=>{await nas?.close();await rm(folder,{recursive:true,force:true});});
    async function start(adminOrigin){nas=await createNASServer({dataDir:folder,publicOrigin,adminOrigin});nas.server.listen(0,'127.0.0.1');await once(nas.server,'listening');}
    await start();await assert.rejects(stat(join(folder,'ops-socket/admin.sock')),{code:'ENOENT'});await nas.close();nas=null;
    await start(origin);
    assert.equal((await stat(join(folder,'ops-socket/admin.sock'))).mode&0o777,0o600);
    assert.equal((await fetch('http://127.0.0.1:'+nas.server.address().port+'/albums')).status,404);
    assert.equal((await privateCall(folder,'/albums')).status,401);
    assert.equal((await privateCall(folder,'/albums',null,{Authorization:'Bearer '+randomBytes(32).toString('hex')})).status,401);
    assert.equal((await privateCall(folder,'/',null,{host:'photos.example'})).status,403);
    assert.equal((await privateCall(folder,'/auth/start',{kind:'register'},{origin:publicOrigin})).status,403);
    for(let n=0;n<5;n++)assert.equal((await privateCall(folder,'/auth/start',{kind:'register',code:'invalid'},{'X-Forwarded-For':'peer-'+n})).status,401);
    await nas.close();nas=null;await start(origin);
    const blocked=await privateCall(folder,'/auth/start',{kind:'register',code:'invalid'});assert.equal(blocked.status,429);assert.ok(+blocked.headers['retry-after']>0);
});
test('account installs require album membership and key possession; expiry cleanup is durable and scoped',async t=>{
    const folder=await mkdtemp(join(tmpdir(),'pp-devices-')),db=openAlbumDatabase(folder);
    t.after(async()=>{db.close();await rm(folder,{recursive:true,force:true});});
    const ops=operations(db,folder,'feedmebro',50);
    function album(owner){
        const id=randomUUID();db.sqlite.prepare('INSERT INTO friend_albums VALUES(?,?,?,?,?)').run(id,owner,'聚会',randomUUID(),Date.now());
        db.sqlite.prepare('INSERT INTO friend_album_members(album_id,member) VALUES(?,?)').run(id,owner);return id;
    }
    const id=album('first'),other=album('second');
    assert.equal(ops.list('',0).length,2);assert.equal(ops.detail(id).people[0].devices.length,0);
    for(let i=0;i<2;i++){
        const pair=generateKeyPairSync('ec',{namedCurve:'prime256v1'}),key=pair.publicKey.export({format:'der',type:'spki'}).toString('base64');
        assert.throws(()=>ops.deviceProof(other,'first',{key}),{status:404});
        const {nonce}=ops.deviceProof(id,'first',{key});
        const proof={key,signature:sign('sha256',Buffer.from(nonce),pair.privateKey).toString('base64')};
        assert.deepEqual(ops.deviceProof(id,'first',proof),{ok:true});assert.throws(()=>ops.deviceProof(id,'first',proof),{status:403});
    }
    assert.equal(ops.detail(id).devices,2);assert.equal(ops.detail(other).devices,0);
    await ops.change(id,'edit',{version:0,title:'新名字',capacity:10,inviteMode:'paused'},'test');
    await assert.rejects(ops.change(id,'edit',{version:0,title:'不能覆盖',capacity:10,inviteMode:'link'},'test'),{status:409});
    await ops.change(id,'dissolve',{version:1,confirm:'新名字'},'test');assert.ok(!ops.active(id));assert.ok(ops.active(other));
    await mkdir(join(folder,'media',id),{recursive:true});await writeFile(join(folder,'media',id,'fixture'),'test');
    await ops.purge();assert.ok(await stat(join(folder,'media',id)));
    db.sqlite.prepare('UPDATE nas_lifecycle SET until_ms=1 WHERE id=?').run(id);
    await assert.rejects(ops.change(id,'restore',{version:2,confirm:'新名字'},'test'),{status:409});
    await ops.purge();await ops.purge();await assert.rejects(stat(join(folder,'media',id)),{code:'ENOENT'});
    assert.deepEqual(ops.list('',0).map(a=>a.id),[other]);assert.equal(ops.active(id),false);
});
