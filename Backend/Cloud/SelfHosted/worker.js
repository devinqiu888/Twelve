import session from '../Session/index.js';
import {AlbumEventRoom as BaseRoom} from '../Session/AlbumEventRoom.js';
import transfer from '../Transfer/index.js';
import {admin} from './admin.js';
import {allowConnection,checkMember,exchange,mac,policy} from './access.js';
import {pruneOfficialStatistics,refreshOfficialStorage} from '../Statistics/storage.js';

const json=(data,status=200)=>Response.json(data,{status,headers:{'Cache-Control':'private, no-store'}});
export class AlbumEventRoom extends BaseRoom {
    async socketAllowed(member,attachment){
        const db=this.env.CLOUDSTORAGE_DB;
        if((await policy(db)).epoch!==(attachment.siteEpoch ?? ''))return false;
        try{await checkMember(db,member);return true;}catch{return false;}
    }
}
export default {
    async fetch(request,env,ctx){
        try{
            const url=new URL(request.url);
            const api=env.FRIEND_ALBUM_PUBLIC_ORIGIN, files=new URL(env.FRIEND_ALBUM_TRANSFER_BASE_URL).origin;
            if(new Set([api,files,env.ADMIN_ORIGIN]).size!==3 || ![api,files,env.ADMIN_ORIGIN].every(s=>s?.startsWith('https://')))
                return json({error:'请为相册、文件和管理后台配置三个独立 HTTPS 域名'},503);
            if(url.origin===env.ADMIN_ORIGIN)return await admin(request,env);
            if(url.origin!==api && url.origin!==files)return json({code:'NOT_FOUND'},404);
            const db=env.CLOUDSTORAGE_DB;
            const p=await policy(db);
            if(url.origin===api && url.pathname==='/friend-albums/connection' && request.method==='POST')
                return p.enabled ? json(await exchange(env,request)) : json({code:'NOT_FOUND'},404);
            const runtime={...env,SELFHOST_SITE_EPOCH:p.epoch,
                CLOUDSTORAGE_TRANSFER_SECRET:p.epoch?await mac(env,'transfer',p.epoch):env.CLOUDSTORAGE_TRANSFER_SECRET,
                async checkSiteMember(member){
                    if(url.origin===api && p.enabled)await allowConnection(db,request.headers.get('X-Twelve-Connection'));
                    await checkMember(db,member);
                },
                observeSiteMember(member){
                    const now=Date.now();
                    ctx.waitUntil(db.prepare(`INSERT INTO site_identities(member,seen) VALUES(?,?) ON CONFLICT(member)
                        DO UPDATE SET seen=excluded.seen WHERE seen<excluded.seen-60000`).bind(member,now).run());
                }};
            if(url.origin===files)return await transfer.fetch(request,runtime,ctx);
            if(url.pathname==='/' && request.method==='GET')return Response.redirect(api+'/friend-albums/connect',302);
            const response=await session.fetch(request,runtime,ctx);
            if(url.pathname==='/friend-albums/server-info' && request.method==='GET' && response.ok)
                return json({...await response.json(),...(p.enabled?{connectionPassword:1}:{})});
            return response;
        }catch(error){return json({code:error.code??'SERVICE_UNAVAILABLE',error:error.status?error.message:'服务暂不可用'},error.status??503);}
    },
    scheduled(event,env,ctx){
        transfer.scheduled(event,env,ctx);
        ctx.waitUntil((async()=>{
            await refreshOfficialStorage(env,Date.now(),12,env.FRIEND_ALBUM_OBJECT_PREFIX ?? 'friend-albums');
            await pruneOfficialStatistics(env.CLOUDSTORAGE_DB);
        })());
    }
};
