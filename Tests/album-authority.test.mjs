import assert from 'node:assert/strict';
import test from 'node:test';
import { Miniflare } from 'miniflare';
import { mkdtemp,readFile,rm } from 'node:fs/promises';
import { join } from 'node:path';
import { tmpdir } from 'node:os';
import { openAlbumDatabase } from '../Backend/NAS/database.mjs';
import { administer } from '../Backend/Cloud/Session/albumAuthority.js';
import { create,albums,requireMember } from '../Backend/Cloud/Session/albumService.js';
import { applyToAlbum,changeMembers,members,previewInvitation } from '../Backend/Cloud/Session/membership.js';

test('NAS album owner delegation and accepted ownership transfer', async t=>{
    const dir = await mkdtemp(join(tmpdir(),'album-authority-'));
    const db = openAlbumDatabase(dir);
    t.after(async()=>{db.close();await rm(dir,{recursive:true,force:true});});
    await checkAlbumAuthority(db);
});

test('D1 album owner delegation and accepted ownership transfer', async t=>{
    const worker = new Miniflare({ modules:true, script:'export default {fetch(){return new Response()}}', d1Databases:['DB'] });
    t.after(() => worker.dispose());
    const db = await worker.getD1Database('DB');
    const sql = await readFile(new URL('../Backend/Cloud/schema.sql',import.meta.url),'utf8');
    await db.batch(sql.split(';').map(s=>s.trim()).filter(Boolean).map(s=>db.prepare(s)));
    await checkAlbumAuthority(db);
});

async function checkAlbumAuthority(db) {
    const owner='creator',friend='friend',guest='guest',albumID=crypto.randomUUID();
    await create(db,owner,{id:albumID,title:'Hike'});
    const album=await requireMember(db,owner,albumID);
    const apply = person => applyToAlbum(db,person,{invitation:album.invitation,name:person});
    await apply(friend);
    const target=(await members(db,album,owner)).requests[0].id;
    await changeMembers(db,album,owner,{action:'approve',id:target});
    function act(action,user,proofUser=user,id=target) {
        return administer(db,album,user,{action,id,proof:'sample'},async(_proof,scope)=>{
            assert.equal(scope,[albumID,action,id].join(':'));
            return proofUser;
        });
    }
    await assert.rejects(act('delegate',owner,guest),{status:403});
    await act('delegate',owner);
    await apply(guest);
    const queue=await members(db,album,friend);
    assert.equal(queue.isOwner,false);
    await changeMembers(db,album,friend,{action:'approve',id:queue.requests[0].id});
    await assert.rejects(changeMembers(db,album,friend,{action:'remove',id:target}),{status:403});
    await act('undelegate',owner);
    await assert.rejects(members(db,album,friend),{status:403});
    await act('offer',owner);
    assert.equal((await albums(db,friend))[0].handoffID,target);
    await assert.rejects(act('accept',guest),{status:409});
    await changeMembers(db,album,owner,{action:'cancelOffer'});
    await assert.rejects(act('accept',friend),{status:409});
    await act('offer',owner);
    await act('accept',friend);
    const updated=await requireMember(db,friend,albumID);
    assert.equal(updated.owner,friend);
    await assert.rejects(members(db,updated,owner),{status:403});
    assert.equal((await members(db,updated,friend)).members.length,2);
    await assert.rejects(act('delegate',owner),{status:409});
    await db.prepare('UPDATE friend_album_settings SET expires=1 WHERE album_id=?').bind(albumID).run();
    await assert.rejects(previewInvitation(db,'new',album.invitation),{status:404});
    await assert.rejects(apply('new'),{status:404});
}
