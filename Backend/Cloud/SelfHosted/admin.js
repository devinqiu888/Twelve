import {inviteFields,inviteOptions,adminSessionSeconds} from '../inviteOptions.js';
import {page} from './page.js';
import {escape,recordsNav,recordsPage,stamp} from './records.js';
import {operationPage,operationPost} from './operations.js';
import {albumOverview,statisticsPage} from '../Statistics/adminPage.js';
import {budget,digest,issue,policy,random,revoke,setMode} from './access.js';

const nav='<nav><a href="/">运营概览</a><a href="/invites">连接邀请码</a><a href="/identities">身份访问</a><a href="/records/albums">相册管理</a><a href="/statistics">存储与统计</a><a href="/manage/settings">服务设置</a></nav>';
const form=(path,html)=>`<form action="${path}" method="post">${html}</form>`;
const button=(path,label,fields={})=>form(path,Object.entries(fields).map(([key,value])=>
    `<input type="hidden" name="${key}" value="${escape(value)}">`).join('')+`<button>${label}</button>`);
const view=(title,body,status=200,authenticated=true)=>{
    const html=authenticated?nav+body:body;
    const res=page(html,status,title,'自建服务后台');
    res.headers.set('Referrer-Policy','same-origin');
    return res;
};
const redirect=(location,cookie)=>{
    const headers={'Location':location,'Cache-Control':'private, no-store'};
    if(cookie)headers['Set-Cookie']=cookie;
    return new Response(null,{status:303,headers});
};
const cookie=(value,age)=>`__Host-pp-self=${value}; Secure; HttpOnly; Path=/; SameSite=Strict; Max-Age=${age}`;
const paging=(page,more,q='')=>`<p>第 ${page} 页 · ${page>1?`<a href="?page=${page-1}&amp;q=${encodeURIComponent(q)}">上一页</a>`:''} ${more?`<a href="?page=${page+1}&amp;q=${encodeURIComponent(q)}">下一页</a>`:''}</p>`;
const clean=body=>body.replace(recordsNav,'').replaceAll('/records/devices?q=','/identities?q=');

export async function admin(req,env){
    const url=new URL(req.url), path=url.pathname, db=env.CLOUDSTORAGE_DB;
    if(typeof env.ADMIN_PASSWORD!=='string' || !/^[a-f0-9]{64}$/.test(env.ADMIN_PASSWORD))
        return view('自建管理登录','<p>请先配置本实例的管理员密钥。</p>',503,false);
    const post=req.method==='POST';
    if(!post && req.method!=='GET')return view('方法无效','',405,false);
    if(post && req.headers.get('Origin')!==env.ADMIN_ORIGIN)return view('请求来源无效','',403,false);
    const sessionKey=value=>digest('console:'+env.ADMIN_PASSWORD+':'+value);
    const token=/(?:^|;\s*)__Host-pp-self=([a-f0-9]{64})(?:;|$)/.exec(req.headers.get('Cookie')??'')?.[1];
    const session=token?await sessionKey(token):null;
    if(path==='/login' && post){
        await budget(db,'admin-login',req);
        const input=(await req.formData()).get('password');
        if(typeof input!=='string'||input.length!==64 || await digest(input)!==await digest(env.ADMIN_PASSWORD))
            return view('登录失败','<p>管理员密钥无效。</p><a href="/">返回登录</a>',403,false);
        const value=random(),now=Date.now();
        await db.batch([db.prepare('DELETE FROM site_console_sessions WHERE expires<=?').bind(now),
            db.prepare('INSERT INTO site_console_sessions VALUES(?,?)').bind(await sessionKey(value),now+adminSessionSeconds*1000)]);
        return redirect('/',cookie(value,adminSessionSeconds));
    }
    if(!session || !await db.prepare('SELECT 1 FROM site_console_sessions WHERE digest=? AND expires>?').bind(session,Date.now()).first())
        return view('自建管理登录',form('/login','<label>管理员密钥 <input type="password" name="password" required autocomplete="current-password"></label> <button>登录</button>'),path==='/'&&!post?200:403,false);
    if(post && path==='/logout'){
        await db.prepare('DELETE FROM site_console_sessions WHERE digest=?').bind(session).run();
        return redirect('/',cookie('',0));
    }
    const manage=/^\/manage\/(settings|album|member|scan)$/.exec(path)?.[1];
    if(manage){
        const result=post?await operationPost(manage,await req.formData(),env):await operationPage(manage,url,env);
        return result.location?redirect(result.location):view(result.heading,clean(result.body),result.status);
    }
    if(post && path.startsWith('/invites/')){
        const data=await req.formData();
        if(path==='/invites/policy' && ['0','1'].includes(data.get('enabled'))){
            await setMode(db,Number(data.get('enabled')));return redirect('/invites');
        }
        if(path==='/invites/issue'){
            const options=inviteOptions(data);
            const code=await issue(env,options);
            return view('新连接邀请码','<p>有效期 '+options.days+' 天，共 '+options.maxUses+' 个连接名额。请在客户端连接密码输入框填写。</p><code>'+code+'</code><a href="/invites">返回邀请码</a>');
        }
        if(path==='/invites/revoke' && /^[a-f0-9-]{36}$/.test(data.get('id')??'')){
            await revoke(db,data.get('id'));return redirect('/invites');
        }
        return view('操作参数无效','',400);
    }
    if(post && path==='/identities'){
        const data=await req.formData(),member=data.get('member'),paused=data.get('paused');
        if(typeof member!=='string'||!/^[a-f0-9]{64}$/.test(member)||!['0','1'].includes(paused))return view('身份参数无效','',400);
        const row=await db.prepare(`INSERT INTO site_identities(member,seen,paused) SELECT ?,0,? WHERE
            EXISTS(SELECT 1 FROM friend_album_members WHERE member=?) OR EXISTS(SELECT 1 FROM site_identities WHERE member=?)
            ON CONFLICT(member) DO UPDATE SET paused=excluded.paused`).bind(member,Number(paused),member,member).run();
        return row.meta.changes?redirect('/identities?q='+member.slice(0,8)):view('身份不存在','',404);
    }
    if(post)return view('操作不存在','',404);
    if(path==='/')return view('运营概览',await albumOverview(db)+
        '<p>本实例连接邀请码'+((await policy(db)).enabled?'已启用':'已关闭')+'。</p><a href="/invites">管理连接邀请码</a>');
    if(path==='/records/albums'){
        const result=await recordsPage(db,'albums',url);return view('相册管理',clean(result.body),result.status);
    }
    if(path==='/statistics'){
        const result=await statisticsPage(db,url,Date.now(),true);
        const job=await db.prepare('SELECT phase FROM official_storage_job WHERE id=1').first();
        return view('存储与统计',(job?.phase==='idle'?button('/manage/scan','重新扫描存储'):'<p>扫描已排队或执行中。</p>')+result.body,result.status);
    }
    const current=Number(url.searchParams.get('page')??1);
    if(!Number.isInteger(current)||current<1||current>1000000)return view('页码无效','',400);
    if(path==='/identities'){
        const q=(url.searchParams.get('q')??'').toLowerCase();
        if(!/^[a-f0-9]{0,64}$/.test(q))return view('身份编号无效','',400);
        const {results}=await db.prepare(`SELECT i.member,s.seen,COALESCE(s.paused,0) AS paused,
            (SELECT COUNT(*) FROM friend_album_members WHERE member=i.member) AS albums
            FROM (SELECT member FROM friend_album_members UNION SELECT member FROM site_identities) i
            LEFT JOIN site_identities s USING(member) WHERE instr(i.member,?)=1 ORDER BY i.member LIMIT 26 OFFSET ?`)
            .bind(q,(current-1)*25).all();
        return view('身份访问','<form><label>身份编号前缀 <input name="q" value="'+escape(q)+'"></label> <button>查询</button></form>'+
            (results.slice(0,25).map(r=>`<article><strong>${escape(r.member.slice(0,8))}</strong> · ${r.albums} 本相册 · 最近访问 ${stamp(r.seen)} · ${r.paused?'已暂停':'允许'}`+
                button('/identities',r.paused?'恢复访问':'暂停访问',{member:r.member,paused:r.paused?'0':'1'})+'</article>').join('')||'<p>没有符合条件的身份。</p>')+paging(current,results.length>25,q));
    }
    if(path==='/invites'){
        const p=await policy(db);
        const {results}=await db.prepare('SELECT id,expires,used,revoked,max_uses,(SELECT COUNT(*) FROM site_connection_grants WHERE invite_id=i.id) AS uses FROM site_invites i ORDER BY created DESC,id LIMIT 26 OFFSET ?').bind((current-1)*25).all();
        return view('连接邀请码','<p>'+ (p.enabled?'新连接需要本实例签发的五位邀请码。':'当前无需连接邀请码。')+' 切换会作废已有邀请码和连接凭据。</p>'+
            button('/invites/policy',p.enabled?'关闭邀请码要求':'启用邀请码',{enabled:p.enabled?'0':'1'})+(p.enabled?form('/invites/issue',inviteFields+'<button>签发五位邀请码</button>'):'')+
            (results.slice(0,25).map(r=>`<article>${escape(r.id.slice(0,8))} · ${r.revoked?'已撤销':r.uses>=r.max_uses?'已兑换':r.expires>Date.now()?'待兑换':'已过期'} · 已用 ${r.uses} / ${r.max_uses} · ${stamp(r.expires)} 到期`+
                (!r.revoked&&(r.used||r.expires>Date.now())?button('/invites/revoke',r.used?'撤销本码及其连接':'撤销邀请码',{id:r.id}):'')+'</article>').join('')||'<p>尚无邀请码记录。</p>')+paging(current,results.length>25));
    }
    return view('页面不存在','',404);
}
