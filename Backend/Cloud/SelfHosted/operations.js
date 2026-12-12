import {moderateMember} from '../Session/membership.js';
import {escape,recordsNav,stamp} from './records.js';

const validMember = value => typeof value === 'string' && /^[0-9a-f]{64}$/.test(value);
const validAlbum = value => typeof value === 'string' && /^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i.test(value);
const form = (path,controls) => `<form method="post" action="/manage/${path}">${controls}</form>`;
const hidden = (name,value) => `<input type="hidden" name="${name}" value="${escape(value)}">`;
const number = (name,label,value,max) => `<label>${label} <input type="number" name="${name}" value="${value}" min="1" max="${max}" required></label>`;
const integer = (value,max) => /^[1-9][0-9]*$/.test(value ?? '') && Number(value)<=max;
const result = (heading,body,status=200) => ({heading,body:recordsNav+body,status});
const changed = (path,row) => row.meta.changes ? {location:path} : result('状态已变化','<p>记录已变更，请刷新后重新操作。</p>',409);
const bad = () => result('操作参数无效','<p>请返回核对输入值。</p>',400);
const option = (value,label,selected) => `<option value="${value}"${selected===value?' selected':''}>${label}</option>`;
const serviceFields = 'name,default_album_mib,create_policy';

export async function operationPage(kind,url,env) {
    const db=env.CLOUDSTORAGE_DB;
    const quotaMax=env.SELFHOST_CONSOLE==='enabled'?1048576:51200;
    if (kind==='settings') {
        const settings=await db.prepare('SELECT '+serviceFields+' FROM friend_album_instance WHERE id=1').first();
        return result('服务设置','<section><h2>相册服务</h2>'+form('settings',
            `<label>服务名称 <input name="name" maxlength="80" required value="${escape(settings.name ?? env.FRIEND_ALBUM_NAME ?? 'Twelve')}"></label>`+
            number('quota','新相册默认容量（MiB）',settings.default_album_mib,quotaMax)+
            `<label>创建新相册 <select name="policy">${option('members','允许已准入设备创建',settings.create_policy)}${option('admin','仅实例管理员可创建',settings.create_policy)}</select></label>
            <p>默认容量用于之后创建的相册。未绑定实例管理员时，选择「仅实例管理员」会暂停新建相册。</p><button>保存服务设置</button>`)+'</section>');
    }
    if (kind==='album') {
        const id=url.searchParams.get('id');
        if (!validAlbum(id) || !/^[1-9]\d{0,7}$/.test(url.searchParams.get('page') ?? '1')) return bad();
        const a=await db.prepare(`SELECT a.title,COALESCE(x.mode,'approval') AS mode,COALESCE(l.dissolved,0) AS dissolved,
            COALESCE(x.quota_mib,x.limit_mib,5120) AS quota,COALESCE(x.limit_mib,5120) AS ceiling,COALESCE(x.album_limit,4) AS downloads,COALESCE(x.member_limit,2) AS personal
            FROM friend_albums a LEFT JOIN friend_album_settings x ON x.album_id=a.id LEFT JOIN friend_album_lifecycle l ON l.album_id=a.id WHERE a.id=?`).bind(id).first();
        if (!a) return result('相册管理','<p>找不到该相册。</p>',404);
        const {results}=await db.prepare(`SELECT m.member,p.id AS application,m.member=a.owner AS owner,m.access AS access
            FROM friend_album_members m JOIN friend_albums a ON a.id=m.album_id
            LEFT JOIN friend_album_applications p ON p.album_id=m.album_id AND p.member=m.member
            WHERE m.album_id=? ORDER BY owner DESC,m.member`).bind(id).all();
        const tags={view:'浏览',download:'下载',contribute:'上传'};
        const target = application => hidden('id',id)+hidden('application',application);
        const members=results.map(m=>{
            const identity=`<a href="/records/devices?q=${encodeURIComponent(m.member)}">${escape(m.member.slice(0,8))}</a>`;
            if (m.owner || !m.application || a.dissolved) return '<li>'+identity+' · '+(m.owner?'所有者':tags[m.access])+'</li>';
            return '<li>'+identity+form('member',target(m.application)+
                `<label>成员权限 <select name="access">${Object.entries(tags).map(([v,label])=>option(v,label,m.access)).join('')}</select></label>
                <button name="action" value="access">保存权限</button>`)+
                '<details><summary>移除此成员</summary>'+form('member',target(m.application)+hidden('action','remove')+
                '<label><input type="checkbox" name="confirm" value="yes" required> 确认移出此相册</label><button>移除成员</button>')+'</details></li>';
        }).join('');
        const requests=await db.prepare("SELECT id,name,note FROM friend_album_applications WHERE album_id=? AND status='pending' ORDER BY created,id LIMIT 26 OFFSET ?")
            .bind(id,(Number(url.searchParams.get('page') || 1)-1)*25).all();
        const page=Number(url.searchParams.get('page') || 1);
        const reviews=requests.results.slice(0,25).map(r=>'<li>'+escape(r.name)+' '+escape(r.note)+
            (a.dissolved?'':form('member',target(r.id)+'<button name="action" value="approve">通过</button> <button name="action" value="deny">拒绝</button>'))+'</li>').join('');
        const paging=(page>1?`<a href="?id=${id}&amp;page=${page-1}">上一页</a> `:'')+
            (requests.results.length>25?`<a href="?id=${id}&amp;page=${page+1}">下一页</a>`:'');
        const settings=hidden('id',id)+`<label>加入方式 <select name="mode">${option('approval','需审批',a.mode)}${option('paused','暂停加入',a.mode)}${option('link','持链接直接加入',a.mode)}</select></label>`+
            number('ceiling','服务配额上限（MiB）',a.ceiling,quotaMax)+number('quota','相册容量（MiB）',a.quota,quotaMax)+number('downloads','同时下载原件数',a.downloads,128)+number('personal','每台设备同时下载数',a.personal,128)+
            '<button>保存相册设置</button>';
        return result('相册管理','<section><h2>'+escape(a.title)+'</h2>'+(a.dissolved?'<p>相册已解散。</p>':form('album',settings))+'</section><section><h2>待审批申请</h2>'+(reviews?'<ul>'+reviews+'</ul>':'<p>没有待处理申请。</p>')+paging+'</section><section><h2>成员（'+results.length+'）</h2><ul>'+members+'</ul></section>');
    }
    return result('运营后台','<p>找不到此页面。</p>',404);
}

export async function operationPost(kind,data,env) {
    if (!data) return bad();
    const db=env.CLOUDSTORAGE_DB, get=name=>data.get(name);
    const quotaMax=env.SELFHOST_CONSOLE==='enabled'?1048576:51200;
    if (kind==='settings') {
        const name=get('name'), policy=get('policy'), quota=get('quota');
        if (typeof name!=='string' || !name.trim() || name.trim().length>80 || !['members','admin'].includes(policy) || !integer(quota,quotaMax)) return bad();
        return changed('/manage/settings',await db.prepare('UPDATE friend_album_instance SET name=?,default_album_mib=?,create_policy=? WHERE id=1')
            .bind(name.trim(),Number(quota),policy).run());
    }
    if (kind==='member') {
        const id=get('id'), application=get('application'), action=get('action'), access=get('access');
        if (!validAlbum(id) || typeof application!=='string' || !/^[a-f0-9-]{1,36}$/i.test(application) ||
            !['approve','deny','remove','access'].includes(action) || (action==='remove' && get('confirm')!=='yes') ||
            (action==='access' && !['view','download','contribute'].includes(access))) return bad();
        await moderateMember(db,id,{id:application,action,access},env.SELFHOST_CONSOLE!=='enabled');
        return {location:'/manage/album?id='+id};
    }
    if (kind==='album') {
        const id=get('id'), mode=get('mode'), ceiling=get('ceiling'), quota=get('quota'), downloads=get('downloads'), personal=get('personal');
        if (!validAlbum(id) || !['approval','link','paused'].includes(mode) || !integer(ceiling,quotaMax) || !integer(quota,Number(ceiling)) || !integer(downloads,128) || !integer(personal,Number(downloads))) return bad();
        const active=' FROM friend_albums a WHERE a.id=? AND NOT EXISTS(SELECT 1 FROM friend_album_lifecycle l WHERE l.album_id=a.id AND dissolved=1)';
        const saved=await db.prepare(`INSERT INTO friend_album_settings(album_id,mode,limit_mib,quota_mib,album_limit,member_limit)
            SELECT id,?,?,?,?,?${active} ON CONFLICT(album_id) DO UPDATE SET mode=excluded.mode,limit_mib=excluded.limit_mib,
            quota_mib=excluded.quota_mib,album_limit=excluded.album_limit,member_limit=excluded.member_limit`)
            .bind(mode,Number(ceiling),Number(quota),Number(downloads),Number(personal),id).run();
        return changed('/manage/album?id='+id,saved);
    }
    if (kind==='scan') {
        await db.prepare(`UPDATE official_storage_job SET phase='albums',cursor='',generation=generation+1,started=?
            WHERE id=1 AND phase='idle' AND lease_until<=?`).bind(Date.now(),Date.now()).run();
        return {location:'/statistics'};
    }
    return result('运营后台','<p>找不到此操作。</p>',404);
}
