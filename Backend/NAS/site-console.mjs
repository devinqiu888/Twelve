import {createHmac} from 'node:crypto';
import {httpError} from '../Cloud/errors.js';
import {provisionPassword} from './connection-gate.mjs';
import {transaction} from './operations.mjs';

export function siteConsole(db,ops,admission,config) {
    db.exec(`CREATE TABLE IF NOT EXISTS nas_paused_members(member TEXT PRIMARY KEY);
        CREATE TABLE IF NOT EXISTS nas_member_activity(member TEXT PRIMARY KEY,seen INTEGER NOT NULL);`);
    const key=db.prepare("SELECT value FROM nas_settings WHERE name='transfer-key'").get().value;
    db.function('nas_console_identity',{deterministic:true},member=>createHmac('sha256',key).update('console-identity:'+member).digest('hex'));
    const identities='SELECT member FROM friend_album_members UNION SELECT member FROM nas_paused_members UNION SELECT member FROM nas_member_activity';
    return {
        check(member) {
            if(db.prepare('SELECT 1 FROM nas_paused_members WHERE member=?').get(member))
                throw httpError(403,'ACCESS_PAUSED','此 NAS 的管理员已暂停此身份访问');
        },
        seen(member) {
            const now=Date.now();
            db.prepare(`INSERT INTO nas_member_activity VALUES(?,?) ON CONFLICT(member) DO UPDATE SET seen=excluded.seen
                WHERE seen<excluded.seen-60000`).run(member,now);
        },
        settings() {
            const row=db.prepare('SELECT name,create_policy AS policy,default_album_mib AS quota FROM friend_album_instance WHERE id=1').get();
            const totals=db.prepare(`SELECT (SELECT COUNT(*) FROM friend_albums) AS albums,
                (SELECT COUNT(DISTINCT member) FROM friend_album_members) AS members,
                COALESCE(SUM(CASE WHEN state='ready' THEN bytes ELSE 0 END),0) AS stored,
                COALESCE(SUM(CASE WHEN state!='ready' THEN bytes ELSE 0 END),0) AS reserved FROM friend_album_media`).get();
            return {...row,name:row.name??config.name,...totals,mode:config.mode,totalGiB:config.totalGiB};
        },
        identities(page) {
            if(!Number.isSafeInteger(page)||page<0||page>1000000)throw httpError(400,'INVALID_PAGE','页码无效');
            const rows=db.prepare(`SELECT nas_console_identity(i.member) AS id,COUNT(m.album_id) AS albums,p.member IS NOT NULL AS paused,a.seen
                FROM (${identities}) i LEFT JOIN nas_member_activity a ON a.member=i.member
                LEFT JOIN friend_album_members m ON m.member=i.member LEFT JOIN nas_paused_members p ON p.member=i.member
                GROUP BY i.member ORDER BY i.member LIMIT 26 OFFSET ?`).all(page*25);
            return {rows:rows.slice(0,25),more:rows.length>25,mode:config.mode};
        },
        change(action,data,actor) {
            if(action==='policy'){
                if(data.enabled===false && config.publicTLS && db.prepare("SELECT value FROM nas_settings WHERE name='connection-admission'").get().value==='null')
                    throw httpError(409,'PASSWORD_REQUIRED','此直连 HTTPS 实例需先设置连接密码，再关闭邀请模式');
                return admission.invites.set(data.enabled,actor);
            }
            if(action==='issue')return admission.invites.issue(actor,data);
            if(action==='revoke')return admission.invites.revoke(data.id,actor);
            if(action==='rotate'){
                if(data.confirm!==true) throw httpError(400,'CONFIRM_REQUIRED','请确认更换连接密码');
                const password=provisionPassword(db);
                ops.audit(actor,null,'更换连接密码');return {password};
            }
            return transaction(db,()=>{
                if(action==='settings'){
                    const {name,policy,quota}=data;
                    if(typeof name!=='string'||!name.trim()||name.trim().length>80||!['members','admin'].includes(policy)||
                        !Number.isSafeInteger(quota)||quota<1||quota>Math.min(1048576,config.totalGiB*1024))
                        throw httpError(400,'INVALID_SETTINGS','请检查服务名称、创建权限和容量');
                    db.prepare('UPDATE friend_album_instance SET name=?,create_policy=?,default_album_mib=? WHERE id=1').run(name.trim(),policy,quota);
                    ops.audit(actor,null,'保存服务设置');return {ok:true};
                }
                if(action==='identity'){
                    if(typeof data.id!=='string'||!/^[0-9a-f]{64}$/.test(data.id)||typeof data.paused!=='boolean')throw httpError(400,'INVALID_MEMBER','身份无效');
                    const real=db.prepare('SELECT member FROM ('+identities+') WHERE nas_console_identity(member)=?').get(data.id);
                    if(!real)throw httpError(404,'UNKNOWN_MEMBER','身份不存在');
                    const result=data.paused ? db.prepare('INSERT OR IGNORE INTO nas_paused_members VALUES(?)').run(real.member) :
                        db.prepare('DELETE FROM nas_paused_members WHERE member=?').run(real.member);
                    if(!result.changes)throw httpError(409,'MEMBER_CHANGED','身份或状态已变更');
                    ops.audit(actor,null,(data.paused?'暂停':'恢复')+'身份 '+data.id.slice(0,8));return {ok:true};
                }
                throw httpError(404,'NOT_FOUND','地址不存在');
            });
        }
    };
}
