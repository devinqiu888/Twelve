import { randomUUID, createHmac, randomBytes, createPublicKey, verify, createHash } from 'node:crypto';
import { rm } from 'node:fs/promises';
import { join } from 'node:path';
import { httpError } from '../Cloud/errors.js';

const week = 7 * 86400000;
export const uuid = /^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i;
const bad = () => httpError(400,'INVALID_FIELD','请核对输入');
const missing = () => httpError(404,'ALBUM_NOT_FOUND','相册不存在或已解散');
const stale = () => httpError(409,'STALE_ALBUM','相册状态已改变，请刷新');
export function transaction(db, fn) {
    db.exec('BEGIN IMMEDIATE');
    try { const value = fn(); db.exec('COMMIT'); return value; }
    catch (e) { db.exec('ROLLBACK'); throw e; }
}

export function operations(adapter, root, mode, totalGiB) {
    const db = adapter.sqlite;
    const run = (q,...v) => db.prepare(q).run(...v);
    const one = (q,...v) => db.prepare(q).get(...v);
    const all = (q,...v) => db.prepare(q).all(...v);
    db.exec(`CREATE TABLE IF NOT EXISTS nas_devices(album TEXT, member TEXT, device TEXT, seen INTEGER, PRIMARY KEY(album,member,device),
          FOREIGN KEY(album,member) REFERENCES friend_album_members(album_id,member) ON DELETE CASCADE);
        CREATE TABLE IF NOT EXISTS nas_audit(seq INTEGER PRIMARY KEY, at INTEGER, actor TEXT, album TEXT, action TEXT, request TEXT);
        CREATE TABLE IF NOT EXISTS nas_passkey(slot INTEGER PRIMARY KEY CHECK(slot=1), id TEXT NOT NULL, pub BLOB NOT NULL, counter INTEGER NOT NULL);
        CREATE TABLE IF NOT EXISTS nas_throttle(bucket TEXT PRIMARY KEY, n INTEGER NOT NULL, expires INTEGER NOT NULL);`);
    const draining = new Set(), pending = new Map(), challenges = new Map();
    const state = id => one('SELECT * FROM nas_lifecycle WHERE id=?',id);
    const active = id => !draining.has(id) && !state(id)?.until_ms && !state(id)?.app_final;
    const audit = (actor,id,action) => run('INSERT INTO nas_audit(at,actor,album,action,request) VALUES(?,?,?,?,?)',Date.now(),actor,id,action,randomUUID());
    const alias = (kind,id) => createHmac('sha256',adapter.transferKey).update(kind+':'+id).digest('hex').slice(0,12);
    const membership = (id,user) => one('SELECT 1 FROM friend_album_members WHERE album_id=? AND member=?',id,user);
    const select = `SELECT a.id,a.title,a.created, a.owner, coalesce(s.version,0) version, coalesce(s.until_ms,0) until_ms, coalesce(s.app_final,0) app_final,
        coalesce(c.limit_mib,5120) capacity, coalesce(c.mode,'approval') inviteMode,
        (SELECT count(*) FROM friend_album_members WHERE album_id=a.id) members,
        (SELECT count(*) FROM nas_devices WHERE album=a.id) seenDevices,
        (SELECT count(*) FROM friend_album_media WHERE album_id=a.id AND state='ready') items,
        (SELECT coalesce(sum(bytes),0) FROM friend_album_media WHERE album_id=a.id AND state='ready') used,
        (SELECT coalesce(sum(bytes),0) FROM friend_album_media WHERE album_id=a.id AND state!='ready') reserved
        FROM friend_albums a LEFT JOIN nas_lifecycle s ON a.id=s.id LEFT JOIN friend_album_settings c ON c.album_id=a.id`;
    function view({owner,seenDevices,...r}) {
        return {...r,owner:alias('member',owner),devices:mode==='device'?r.members:seenDevices};
    }
    function detail(id) {
        const row=one(select+' WHERE a.id=?',id); if (!row) throw missing();
        const devices=all('SELECT member,device,seen FROM nas_devices WHERE album=? ORDER BY seen DESC',id);
        const groups=new Map();
        for (const r of devices) {
            if (!groups.has(r.member)) groups.set(r.member,[]);
            groups.get(r.member).push({id:alias('device',r.device),seen:r.seen});
        }
        return {...view(row),people:all(`SELECT m.member,p.name,m.assistant FROM friend_album_members m
            LEFT JOIN friend_album_applications p ON p.album_id=m.album_id AND p.member=m.member WHERE m.album_id=? ORDER BY m.member`,id)
            .map(r=>({id:alias('member',r.member),name:r.name,role:r.member===row.owner?'所有者':r.assistant?'协管员':'成员',
                devices:groups.get(r.member)??(mode==='device'?[{id:alias('device',r.member),seen:null}]:[])})),
            history:all('SELECT at,actor,action,request FROM nas_audit WHERE album=? ORDER BY seq DESC LIMIT 30',id)};
    }
    function seen(id,user,device) {
        if (membership(id,user)) run(`INSERT INTO nas_devices VALUES(?,?,?,?) ON CONFLICT(album,member,device)
            DO UPDATE SET seen=excluded.seen WHERE nas_devices.seen<excluded.seen-60000`,id,user,device,Date.now());
    }
    function deviceProof(id,user,input) {
        if(mode==='device'||!membership(id,user)) throw missing();
        const der=Buffer.from(typeof input.key==='string'?input.key:'','base64');
        if(der.length!==91) throw bad();
        let key; try { key=createPublicKey({key:der,format:'der',type:'spki'}); } catch { throw bad(); }
        if(key.asymmetricKeyDetails?.namedCurve!=='prime256v1') throw bad();
        const device=createHash('sha256').update(der).digest('hex'), binding=JSON.stringify([id,user,device,state(id)?.epoch??0]);
        if (!input.signature) {
            for(const [k,c] of challenges) if(c.expires<=Date.now()) challenges.delete(k);
            if(challenges.size>=2048) throw httpError(429,'DEVICE_BUSY','请稍后再试');
            const nonce=randomBytes(32).toString('hex');
            challenges.set(binding,{nonce,expires:Date.now()+60000}); return {nonce};
        }
        const c=challenges.get(binding); challenges.delete(binding);
        if(!c || c.expires<=Date.now() || typeof input.signature!=='string' ||
            !verify('sha256',Buffer.from(c.nonce),key,Buffer.from(input.signature,'base64'))) throw httpError(403,'DEVICE_PROOF','设备登记已过期');
        if(!one('SELECT 1 FROM nas_devices WHERE album=? AND member=? AND device=?',id,user,device) &&
            one('SELECT count(*) n FROM nas_devices WHERE album=? AND member=?',id,user).n>=32) throw httpError(409,'DEVICE_LIMIT','设备登记已满');
        seen(id,user,device);return {ok:true};
    }
    async function guard(id,req,fn) {
        if (!id) return fn();
        if (!active(id)) throw missing();
        if (!pending.has(id)) pending.set(id,new Map());
        const entries=pending.get(id);
        const work=Promise.resolve().then(fn); entries.set(req,work);
        try {return await work;} finally {entries.delete(req); if(!entries.size) pending.delete(id);}
    }
    function validate(row,input,action) {
        if(!row || row.version!==input.version || !!row.until_ms!==(action==='restore') ||
           action==='restore' && (row.app_final || row.until_ms<=Date.now())) throw stale();
        if(action!=='edit' && input.confirm!==row.title) throw bad();
    }
    async function change(id,action,input,actor) {
        if(!uuid.test(id)||!['edit','dissolve','restore'].includes(action)) throw bad();
        if(draining.has(id)) throw stale();
        validate(one(select+' WHERE a.id=?',id),input,action);
        if(action==='dissolve') {
            draining.add(id);
            for(const req of pending.get(id)?.keys()??[]) {req.socket?.destroy();req.destroy();}
        }
        try {
            if(action==='dissolve') await Promise.allSettled([...(pending.get(id)?.values()??[])]);
            transaction(db,()=>{
                validate(one(select+' WHERE a.id=?',id),input,action);
                run('INSERT OR IGNORE INTO nas_lifecycle(id) VALUES(?)',id);
                if(action==='edit') {
                    const title=typeof input.title==='string'?input.title.trim():'';
                    if(!title||title.length>120||!Number.isInteger(input.capacity)||input.capacity<1||
                      input.capacity>Math.min(totalGiB*1024,1048576)||!['approval','link','paused'].includes(input.inviteMode)) throw bad();
                    run('UPDATE friend_albums SET title=? WHERE id=?',title,id);
                    run(`INSERT INTO friend_album_settings(album_id,limit_mib,mode) VALUES(?,?,?)
                        ON CONFLICT(album_id) DO UPDATE SET limit_mib=excluded.limit_mib,mode=excluded.mode,
                        quota_mib=min(friend_album_settings.quota_mib,excluded.limit_mib)`,id,input.capacity,input.inviteMode);
                } else {
                    run('UPDATE nas_lifecycle SET until_ms=?,epoch=epoch+1 WHERE id=?',action==='restore'?0:Date.now()+week,id);
                    run("DELETE FROM friend_album_applications WHERE album_id=? AND status='pending'",id);
                    run('DELETE FROM friend_album_handoffs WHERE album_id=?',id);
                }
                if(action!=='edit') run(`INSERT INTO nas_album_revisions VALUES(?,1)
                    ON CONFLICT(album) DO UPDATE SET revision=revision+1`,id);
                if(action!=='edit'||input.resetInvite===true) run('UPDATE friend_albums SET invitation=? WHERE id=?',randomUUID(),id);
                run('UPDATE nas_lifecycle SET version=version+1 WHERE id=?',id);
                audit(actor,id,action);
            });
        } finally {if(action==='dissolve') draining.delete(id);}
        return detail(id);
    }
    async function purge() {
        for(const {id} of all('SELECT s.id FROM nas_lifecycle s JOIN friend_albums a ON a.id=s.id WHERE s.until_ms>0 AND s.until_ms<=? LIMIT 32',Date.now())){
            if(!uuid.test(id) || pending.has(id)) continue;
            await rm(join(root,'media',id),{recursive:true,force:true});
            transaction(db,()=>{
                for(const table of ['key_requests','legacy_media','encryption','lifecycle','deleted_media','settings','download_streams','parts','transfers','media','handoffs','applications','members'])
                    run('DELETE FROM friend_album_'+table+' WHERE album_id=?',id);
                run('DELETE FROM nas_photo_cleanup WHERE album=?',id);
                run('DELETE FROM friend_albums WHERE id=?',id);
                audit('system',id,'purge');
                // Keep lifecycle tombstone: a client must never reuse this album ID.
            });
        }
    }
    return {active,legacyDissolved:id=>!!state(id)?.until_ms&&!state(id)?.app_final,guard,change,purge,detail,deviceProof,audit,seen,
        list:(query,page)=>all(select+" WHERE instr(lower(a.title),lower(?))>0 OR a.id LIKE ? ORDER BY a.created DESC,a.id LIMIT 50 OFFSET ?",query,query+'%',page*50).map(view),
        invitationID:token=>typeof token==='string'?one('SELECT id FROM friend_albums WHERE invitation=?',token)?.id:null,
        key(id, previous = false){const epoch=Math.max(0,(state(id)?.epoch ?? 0)-Number(previous));return epoch?createHmac('sha256',adapter.transferKey).update(id+':'+epoch).digest('hex'):adapter.transferKey;}
    };
}
