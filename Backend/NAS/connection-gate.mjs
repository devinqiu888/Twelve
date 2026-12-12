import { createHash,createHmac,randomBytes,timingSafeEqual } from 'node:crypto';
import { httpError } from '../Cloud/errors.js';
import { connectionInvites } from './connection-invites.mjs';
import { limited } from './rate-limit.mjs';
import { transaction } from './operations.mjs';

const hash=x=>createHash('sha256').update(x).digest('hex');
const setting='connection-admission';
export function provisionPassword(db){
    // 144 bits of machine-generated entropy; no human-chosen/dictionary passwords.
    const pass=randomBytes(18).toString('base64url');
    transaction(db,()=>{
        db.prepare("INSERT OR REPLACE INTO nas_settings VALUES(?,?)").run(setting,JSON.stringify({hash:hash(pass),epoch:randomBytes(16).toString('hex')}));
        db.prepare("DELETE FROM nas_throttle WHERE bucket LIKE 'connection:%'").run();
    });
    return pass;
}
export function connectionGate(db,secret){
    const config=()=>JSON.parse(db.prepare('SELECT value FROM nas_settings WHERE name=?').get(setting).value);
    const mac=(purpose,x)=>createHmac('sha256',secret).update('nas-connect:'+purpose+':'+x).digest('hex');
    const invites=connectionInvites(db,secret);
    const sessionEpoch=(c,p)=>p.enabled ? 'invite:'+p.epoch : (p.epoch ? p.epoch+':' : '')+c?.epoch;
    function exchange(pass,peer){
        const c=config(),p=invites.policy(),now=Date.now();
        if(!p.enabled && !c?.hash)throw httpError(503,'PASSWORD_NOT_CONFIGURED','请联系部署者在 NAS 终端设置服务连接密码');
        const scopes=[['connection:global',50],['connection:'+hash(peer),5]];
        return transaction(db,()=>{
            db.prepare('DELETE FROM nas_throttle WHERE expires<=?').run(now);
            for(const [b,limit] of scopes){
                const row=db.prepare('SELECT n,expires FROM nas_throttle WHERE bucket=?').get(b);
                if(row?.n>=limit)throw limited(Math.ceil((row.expires-now)/1000));
            }
            const expires=now+90*86400000,payload=expires+'.'+randomBytes(20).toString('hex');
            const valid=p.enabled ? invites.consume(pass,payload,now) : typeof pass==='string' && pass.length===24 &&
                timingSafeEqual(Buffer.from(hash(pass),'hex'),Buffer.from(c.hash,'hex'));
            if(!valid){
                for(const [b] of scopes)db.prepare('INSERT INTO nas_throttle VALUES(?,1,?) ON CONFLICT(bucket) DO UPDATE SET n=n+1').run(b,now+600000);
                return null;
            }
            return {token:payload+'.'+mac('grant',sessionEpoch(c,p)+':'+payload),expires};
        });
    }
    return {invites,required:()=>config()!==null || !!invites.policy().enabled,
        exchange(pass,peer){const result=exchange(pass,peer);if(!result)throw httpError(403,'CONNECTION_DENIED','连接密码或邀请码无效');return result;},
        check(value){
            const c=config(),p=invites.policy();if(c===null && !p.enabled)return;
            const m=typeof value==='string'&&/^(\d{13}\.[0-9a-f]{40})\.([0-9a-f]{64})$/.exec(value);
            if((!p.enabled && !c?.epoch)||!m||Number(m[1].split('.')[0])<=Date.now()||
                !timingSafeEqual(Buffer.from(m[2],'hex'),Buffer.from(mac('grant',sessionEpoch(c,p)+':'+m[1]),'hex')) || (p.enabled && !invites.active(m[1])))
                throw httpError(403,'CONNECTION_REQUIRED','请先输入此 NAS 的服务连接密码');
        },
        transferKey(albumKey){
            const c=config(),p=invites.policy();
            const key=c===null ? albumKey : mac('transfer',String(c.epoch)+':'+albumKey);
            return p.media_epoch ? mac('transfer',p.media_epoch+':'+key) : key;
        }
    };
}
