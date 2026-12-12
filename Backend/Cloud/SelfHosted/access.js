import {inviteOptions} from '../inviteOptions.js';
import {httpError} from '../errors.js';
const text=new TextEncoder();
const hex=value=>Array.from(new Uint8Array(value),b=>b.toString(16).padStart(2,'0')).join('');
export const random=()=>hex(crypto.getRandomValues(new Uint8Array(32)));
export const digest=async value=>hex(await crypto.subtle.digest('SHA-256',text.encode(value)));
export const policy=db=>db.prepare('SELECT enabled,epoch FROM site_policy WHERE id=1').first();
export async function mac(env,purpose,value){
    if(typeof env.CLOUDSTORAGE_TRANSFER_SECRET!=='string'||env.CLOUDSTORAGE_TRANSFER_SECRET.length<32)
        throw new Error('Missing instance secret');
    const key=await crypto.subtle.importKey('raw',text.encode(env.CLOUDSTORAGE_TRANSFER_SECRET),{name:'HMAC',hash:'SHA-256'},false,['sign']);
    return hex(await crypto.subtle.sign('HMAC',key,text.encode('selfhost:'+purpose+':'+value)));
}
export async function budget(db,purpose,request){
    const now=Date.now(),peer=await digest(request.headers.get('CF-Connecting-IP') ?? 'local');
    const spend=db.prepare(`INSERT INTO site_budget VALUES(?,1,?) ON CONFLICT(scope) DO UPDATE SET count=count+1
        WHERE count<? RETURNING count`);
    const [,global,local]=await db.batch([
        db.prepare('DELETE FROM site_budget WHERE expires<=?').bind(now),
        spend.bind(purpose,now+600000,50),spend.bind(purpose+':'+peer,now+600000,5)
    ]);
    if(!global.results.length||!local.results.length)throw httpError(429,'SLOW_DOWN','操作过于频繁，请稍后重试');
}
export async function issue(env,options){
    const {maxUses,days}=inviteOptions(options);
    const db=env.CLOUDSTORAGE_DB,alphabet='23456789ABCDEFGHJKMNPQRSTUVWXYZ',now=Date.now();
    if(!(await policy(db)).enabled)throw httpError(409,'INVITES_OFF','请先启用邀请码');
    for(let attempt=0;attempt<12;attempt++){
        let code='';
        while(code.length<5){
            for(const b of crypto.getRandomValues(new Uint8Array(8))){
                if(b<256-256%alphabet.length)code+=alphabet[b%alphabet.length];
                if(code.length===5)break;
            }
        }
        const row=await db.prepare(`INSERT OR IGNORE INTO site_invites(id,digest,created,expires,max_uses)
            SELECT ?,?,?,?,? FROM site_policy WHERE id=1 AND enabled=1`).bind(crypto.randomUUID(),await mac(env,'code',code),now,now+days*86400000,maxUses).run();
        if(row.meta.changes)return code;
    }
    throw httpError(409,'INVITE_CHANGED','请刷新后重试');
}
export async function exchange(env,request){
    const db=env.CLOUDSTORAGE_DB;
    await budget(db,'exchange',request);
    const input=await request.json().catch(()=>null),code=input?.password;
    if(typeof code!=='string'||code.length!==5)throw httpError(403,'CONNECTION_DENIED','邀请码无效或已使用');
    const expires=Date.now()+90*86400000;
    const payload=expires+'.'+random().slice(0,40);
    const token=payload+'.'+await mac(env,'connection',payload);
    const tokenHash=await digest(token), now=Date.now();
    const [row]=await db.batch([
        db.prepare(`INSERT INTO site_connection_grants(token_hash,invite_id,expires)
            SELECT ?,i.id,? FROM site_invites i WHERE i.digest=? AND i.expires>? AND i.revoked=0
            AND (SELECT COUNT(*) FROM site_connection_grants WHERE invite_id=i.id)<i.max_uses
            AND EXISTS(SELECT 1 FROM site_policy WHERE id=1 AND enabled=1)`)
            .bind(tokenHash,expires,await mac(env,'code',code.toUpperCase()),now),
        db.prepare('UPDATE site_invites SET used=? WHERE changes()=1 AND id=(SELECT invite_id FROM site_connection_grants WHERE token_hash=?)').bind(now,tokenHash)
    ]);
    if(!row.meta.changes)throw httpError(403,'CONNECTION_DENIED','邀请码无效或已使用');
    return {token,expires};
}
export async function allowConnection(db,token){
    if(typeof token==='string' && /^\d{13}\.[a-f0-9]{40}\.[a-f0-9]{64}$/.test(token) && await db.prepare(
        'SELECT 1 FROM site_connection_grants g JOIN site_invites i ON i.id=g.invite_id WHERE g.token_hash=? AND i.revoked=0 AND g.expires>?').bind(await digest(token),Date.now()).first())return;
    throw httpError(403,'CONNECTION_REQUIRED','请先输入此服务的连接邀请码');
}
export async function checkMember(db,member){
    if(await db.prepare('SELECT 1 FROM site_identities WHERE member=? AND paused=1').bind(member).first())
        throw httpError(403,'ACCESS_PAUSED','管理员已暂停此身份的访问');
}
export async function setMode(db,enabled){
    await db.batch([
        db.prepare('UPDATE site_policy SET enabled=?,epoch=? WHERE id=1 AND enabled<>?').bind(enabled,random(),enabled),
        db.prepare('UPDATE site_invites SET revoked=1 WHERE changes()>0 AND revoked=0')
    ]);
}
export async function revoke(db,id){
    const [row]=await db.batch([
        db.prepare('UPDATE site_invites SET revoked=1 WHERE id=? AND revoked=0').bind(id),
        db.prepare('UPDATE site_policy SET epoch=? WHERE id=1 AND changes()>0 AND EXISTS(SELECT 1 FROM site_invites WHERE id=? AND used IS NOT NULL)').bind(random(),id)
    ]);
    if(!row.meta.changes)throw httpError(409,'INVITE_CHANGED','邀请码状态已变化');
}
