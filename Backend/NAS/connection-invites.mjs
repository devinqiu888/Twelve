import {createHmac,randomBytes,randomInt,randomUUID} from 'node:crypto';
import {inviteOptions} from '../Cloud/inviteOptions.js';
import {httpError} from '../Cloud/errors.js';
import {transaction} from './operations.mjs';

const alphabet='23456789ABCDEFGHJKMNPQRSTUVWXYZ';
const epoch=()=>randomBytes(16).toString('hex');
const bad=()=>httpError(400,'INVALID_INPUT','请核对操作参数');

export function connectionInvites(db,secret) {
    db.exec(`CREATE TABLE IF NOT EXISTS nas_invite_policy (
        id INTEGER PRIMARY KEY CHECK(id=1), enabled INTEGER NOT NULL, epoch TEXT NOT NULL, media_epoch TEXT NOT NULL);
        INSERT OR IGNORE INTO nas_invite_policy VALUES(1,0,'','');
        CREATE TABLE IF NOT EXISTS nas_connection_invites (
        id TEXT PRIMARY KEY, digest TEXT UNIQUE NOT NULL, created INTEGER NOT NULL, expires INTEGER NOT NULL,
        used INTEGER, grant TEXT UNIQUE, revoked INTEGER NOT NULL DEFAULT 0);
        CREATE INDEX IF NOT EXISTS nas_invites_created ON nas_connection_invites(created,id);`);
    if (!db.prepare('PRAGMA table_info(nas_connection_invites)').all().some(column=>column.name==='max_uses'))
        db.exec('ALTER TABLE nas_connection_invites ADD COLUMN max_uses INTEGER NOT NULL DEFAULT 1 CHECK(max_uses BETWEEN 1 AND 1000)');
    db.exec(`CREATE TABLE IF NOT EXISTS nas_connection_grants (
        token_hash TEXT PRIMARY KEY, invite_id TEXT NOT NULL REFERENCES nas_connection_invites(id));
        CREATE INDEX IF NOT EXISTS nas_grants_invite ON nas_connection_grants(invite_id);
        INSERT OR IGNORE INTO nas_connection_grants SELECT grant,id FROM nas_connection_invites WHERE grant IS NOT NULL;`);
    const uses='(SELECT COUNT(*) FROM nas_connection_grants WHERE invite_id=i.id)';
    const policy=()=>db.prepare('SELECT enabled,epoch,media_epoch FROM nas_invite_policy WHERE id=1').get();
    const mac=(kind,value)=>createHmac('sha256',secret).update('nas-invite:'+kind+':'+value).digest('hex');
    const audit=(actor,action)=>db.prepare('INSERT INTO nas_audit(at,actor,action,request) VALUES(?,?,?,?)')
        .run(Date.now(),actor,action,randomUUID());
    return {policy,
        list(page) {
            if(!Number.isSafeInteger(page)||page<0||page>1000000) throw bad();
            const rows=db.prepare(`SELECT id,created,expires,used,revoked,max_uses,${uses} AS uses FROM nas_connection_invites i ORDER BY created DESC,id LIMIT 26 OFFSET ?`).all(page*25);
            const counts=db.prepare(`SELECT COUNT(*) AS total, COUNT(CASE WHEN ${uses}<max_uses AND revoked=0 AND expires>? THEN 1 END) AS pending
                FROM nas_connection_invites i`).get(Date.now());
            return {enabled:!!policy().enabled,...counts,rows:rows.slice(0,25),more:rows.length>25};
        },
        set(enabled,actor) {
            if(typeof enabled!=='boolean') throw bad();
            return transaction(db,()=>{
                if(!!policy().enabled!==enabled){
                    db.prepare('UPDATE nas_invite_policy SET enabled=?,epoch=?,media_epoch=? WHERE id=1').run(Number(enabled),epoch(),epoch());
                    db.prepare('UPDATE nas_connection_invites SET revoked=1 WHERE revoked=0').run();
                    audit(actor,enabled?'启用一次性连接邀请码':'关闭一次性连接邀请码');
                }
                return {enabled};
            });
        },
        issue(actor,options) {
            const {maxUses,days}=inviteOptions(options);
            return transaction(db,()=>{
                if(!policy().enabled) throw httpError(409,'INVITES_DISABLED','请先启用一次性连接邀请码');
                const now=Date.now(),expires=now+days*86400000;
                for(let i=0;i<16;i++){
                    const code=Array.from({length:5},()=>alphabet[randomInt(alphabet.length)]).join('');
                    if(db.prepare('INSERT OR IGNORE INTO nas_connection_invites(id,digest,created,expires,max_uses) VALUES(?,?,?,?,?)')
                        .run(randomUUID(),mac('code',code),now,expires,maxUses).changes){
                        audit(actor,'签发连接邀请码');return {code,expires};
                    }
                }
                throw httpError(503,'INVITE_BUSY','签发繁忙，请重试');
            });
        },
        revoke(id,actor) {
            if(typeof id!=='string'||id.length!==36) throw bad();
            return transaction(db,()=>{
                const changed=db.prepare('UPDATE nas_connection_invites SET revoked=1 WHERE id=? AND revoked=0 RETURNING used').get(id);
                if(!changed) throw httpError(409,'INVITE_CHANGED','邀请码状态已变更');
                if(changed.used) db.prepare('UPDATE nas_invite_policy SET media_epoch=? WHERE id=1').run(epoch());
                audit(actor,'撤销连接邀请 '+id.slice(0,8));return {ok:true};
            });
        },
        consume(code,grant,now) {
            if(typeof code!=='string' || code.length!==5) return false;
            const key=mac('code',code.toUpperCase());
            const saved=db.prepare(`INSERT INTO nas_connection_grants(token_hash,invite_id)
                SELECT ?,i.id FROM nas_connection_invites i WHERE i.digest=? AND i.revoked=0 AND i.expires>?
                AND ${uses}<i.max_uses`).run(mac('grant',grant),key,now);
            if(saved.changes)db.prepare('UPDATE nas_connection_invites SET used=? WHERE digest=?').run(now,key);
            return !!saved.changes;
        },
        active(grant) {
            return !!db.prepare('SELECT 1 FROM nas_connection_grants g JOIN nas_connection_invites i ON i.id=g.invite_id WHERE g.token_hash=? AND i.revoked=0').get(mac('grant',grant));
        }
    };
}
