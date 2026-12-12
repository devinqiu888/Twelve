'use strict';
const $=id=>document.getElementById(id);
let csrf='',page=0,view=0;
function notice(text=''){$('status').textContent=text;}
function show(id){if(id!=='site')$('site-secret').textContent='';for(const panel of ['gate','library','album','site'])$(panel).hidden=panel!==id;$('logout').hidden=id==='gate';}
function node(tag,text,root){const el=document.createElement(tag);if(text!=null)el.textContent=text;root?.append(el);return el;}
function button(text,fn,root){const el=node('button',text,root);el.type='button';el.onclick=()=>run(fn,el);return el;}
async function run(fn,el){notice();if(el)el.disabled=true;try{await fn();}catch(e){notice(e.message);}finally{if(el)el.disabled=false;}}
async function api(path,data){
    const r=await fetch(path,{method:data===undefined?'GET':'POST',credentials:'same-origin',headers:data===undefined?{}:
        {'Content-Type':'application/json','X-Console-CSRF':csrf},body:JSON.stringify(data)});
    const value=await r.json();if(!r.ok){if(r.status===401 && !path.startsWith('/auth/')){++view;show('gate');}
        throw Error(value.error+(r.status===429?'（'+(r.headers.get('Retry-After')||'600')+' 秒后重试）':''));}return value;
}
async function verify(kind,extra={}){
    if(!window.PublicKeyCredential || !PublicKeyCredential.parseRequestOptionsFromJSON)
        throw Error('请使用支持通行密钥 JSON 接口的新版浏览器，通过受信任的 HTTPS 访问。');
    const {options,flow}=await api('/auth/start',{kind,...extra});
    const register=kind==='register',publicKey=register?PublicKeyCredential.parseCreationOptionsFromJSON(options):PublicKeyCredential.parseRequestOptionsFromJSON(options);
    const credential=register?await navigator.credentials.create({publicKey}):await navigator.credentials.get({publicKey});
    const result=await api('/auth/finish',{flow,credential:credential.toJSON()});
    if(result.csrf)csrf=result.csrf;
}
const when=n=>n?new Date(n).toLocaleString():'未记录';
const mib=n=>(n/1048576).toLocaleString(undefined,{maximumFractionDigits:1})+' MiB';
async function list(){
    const v=++view,rows=await api('/albums?page='+page+'&q='+encodeURIComponent($('query').value));if(v!==view)return;
    show('library');$('rows').replaceChildren();
    if(!rows.length)node('p','本页没有相册。',$('rows'));
    for(const a of rows){const row=node('div',null,$('rows'));button(a.title,()=>openAlbum(a.id),row);
        node('p',(a.until_ms?'已解散':'正常')+' · '+a.members+' 位成员 · '+a.devices+' 台已登记设备 · '+a.items+' 项媒体 · '+mib(a.used),row);}
    $('page').textContent='第 '+(page+1)+' 页';$('prev').disabled=page===0;$('next').disabled=rows.length<50;
}
function field(text,value,form,type='text'){const label=node('label',text,form),el=node('input',null,label);el.type=type;el.value=value;return el;}
async function openAlbum(id){const v=++view,a=await api('/albums/'+id);if(v===view)detail(a);}
function detail(a){
    show('album');const root=$('record');root.replaceChildren();
    node('small',a.app_final?'DISSOLVED':a.until_ms?'RECYCLE BIN':'ALBUM',root);node('h1',a.title,root);
    node('p',a.id+' · '+a.items+' 项媒体 · 已用 '+mib(a.used)+' · 上传预留 '+mib(a.reserved),root);
    if(a.app_final)node('p','相册所有者已在 App 永久解散，原件将自动清理。',root);
    else if(a.until_ms)node('p','已解散。可恢复至 '+when(a.until_ms)+'，之后进入自动清理。',root);
    node('h2','成员与设备',root);
    for(const p of a.people){node('strong',(p.name||p.role)+' · '+p.role+' · '+p.id,root);
        const ul=node('ul',null,root);if(!p.devices.length)node('li','成员已加入，设备未登记',ul);
        for(const d of p.devices)node('li','设备 '+d.id+' · 最近访问 '+when(d.seen),ul);}
    if(!a.until_ms){
        const edit=node('form',null,root);node('h2','编辑相册',edit);
        const title=field('相册名称',a.title,edit);title.maxLength=120;title.required=true;
        const cap=field('服务分配容量（MiB）',a.capacity,edit,'number');cap.min=1;cap.required=true;
        const mode=node('select',null,node('label','加入方式',edit));
        for(const [v,t] of [['approval','需要审批'],['link','持链接加入'],['paused','暂停邀请']]){const o=node('option',t,mode);o.value=v;}
        mode.value=a.inviteMode;const reset=field('同时作废旧邀请链接','',edit,'checkbox'),save=node('button','保存修改',edit);
        edit.onsubmit=e=>{e.preventDefault();run(async()=>{const r=await api('/albums/'+a.id+'/edit',{version:a.version,title:title.value,capacity:Number(cap.value),inviteMode:mode.value,resetInvite:reset.checked});detail(r);notice('修改已保存');},save);};
    }
    if(!a.app_final){
        const danger=node('details',null,root),action=a.until_ms?'restore':'dissolve',verb=a.until_ms?'恢复':'解散';
        node('summary',verb+'相册',danger);node('p',a.until_ms?'恢复原有成员；旧邀请和旧传输票据不会复活。':
            '影响 '+a.members+' 位成员、'+a.devices+' 台设备。立即停止访问，7 天内可恢复；不能收回已保存到手机的内容。',danger);
        const confirm=field('输入当前相册名确认','',danger);
        button('验证身份并'+verb,async()=>{if(confirm.value!==a.title)throw Error('相册名不匹配');
            await verify(action,{album:a.id,version:a.version});
            detail(await api('/albums/'+a.id+'/'+action,{confirm:confirm.value,version:a.version}));notice('已'+verb);},danger).className='danger';
    }
    node('h2','最近操作',root);const log=node('ul',null,root);for(const e of a.history)node('li',when(e.at)+' · '+e.action+' · '+e.actor,log);
}
$('login').onclick=()=>run(async()=>{await verify('login');await list();},$('login'));
$('register').onclick=()=>run(async()=>{await verify('register',{code:$('code').value});$('code').value='';await list();},$('register'));
$('logout').onclick=()=>run(async()=>{await api('/auth/logout',{});csrf='';location.reload();});
$('search').onsubmit=e=>{e.preventDefault();page=0;run(list);};
$('prev').onclick=()=>{page=Math.max(0,page-1);run(list);};$('next').onclick=()=>{page++;run(list);};$('back').onclick=()=>run(list);
api('/session').then(s=>{csrf=s.csrf;return list();}).catch(()=>show('gate'));

let invitePage=0,identityPage=0;
async function openSite(){
    const version=++view;
    const [settings,invites,identities]=await Promise.all([api('/site/settings'),api('/site/invites?page='+invitePage),api('/site/identities?page='+identityPage)]);
    if(view!==version)return;
    show('site');
    const settingsBox=$('site-settings'),inviteBox=$('site-invites'),people=$('site-identities');
    for(const section of [settingsBox,inviteBox,people])section.replaceChildren();
    node('p',settings.albums+' 本相册 · '+settings.members+' 个成员身份 · 已用 '+mib(settings.stored)+' · 上传预留 '+mib(settings.reserved),settingsBox);
    const edit=node('form',null,settingsBox),name=field('服务名称',settings.name,edit),quota=field('新相册默认容量（MiB）',settings.quota,edit,'number');
    name.required=true;name.maxLength=80;quota.required=true;quota.min=1;quota.max=Math.min(1048576,settings.totalGiB*1024);
    const policy=node('select',null,node('label','创建相册',edit));
    for(const [value,label] of [['members','允许成员创建'],['admin','仅实例管理员创建']]){
        const opt=node('option',label,policy);opt.value=value;
    }
    policy.value=settings.policy;
    const save=node('button','保存服务设置',edit);
    edit.onsubmit=e=>{e.preventDefault();run(async()=>{await api('/site/settings',{name:name.value,policy:policy.value,quota:Number(quota.value)});await openSite();notice('服务设置已保存');},save);};
    node('h2',identities.mode==='device'?'设备访问':'账号访问',people);
    for(const row of identities.rows){
        const line=node('div',null,people);
        node('span',row.id.slice(0,8)+' · '+row.albums+' 本相册 · 最近访问 '+when(row.seen)+' · '+(row.paused?'已暂停':'允许')+' ',line);
        button(row.paused?'恢复访问':'暂停访问',async()=>{await api('/site/identity',{id:row.id,paused:!row.paused});await openSite();},line);
    }
    if(!identities.rows.length)node('p','此页没有成员记录。',people);
    if(identityPage)button('上一页身份',()=>{identityPage--;return openSite();},people);
    if(identities.more)button('下一页身份',()=>{identityPage++;return openSite();},people);
    node('h2','连接邀请码',inviteBox);
    node('p','当前'+(invites.enabled?'要求邀请码':'沿用原连接方式，无需邀请码')+'。切换后已有连接需要重新验证，之前签发的邀请码失效。',inviteBox);
    button(invites.enabled?'关闭邀请码要求':'启用邀请码',async()=>{
        if(!confirm('确认切换此 NAS 的连接方式？'))return;
        await api('/site/policy',{enabled:!invites.enabled});$('site-secret').textContent='';invitePage=0;await openSite();
    },inviteBox);
    const rotate=node('details',null,settingsBox);node('summary','设置或更换共享连接密码',rotate);
    node('p','供无需邀请码的连接方式使用。更换后原密码连接需要重新验证。',rotate);
    button('生成新连接密码',async()=>{
        if(!confirm('确认更换共享连接密码？'))return;
        const value=await api('/site/rotate',{confirm:true});$('site-secret').textContent='新连接密码（仅显示一次） '+value.password;
    },rotate);
    if(invites.enabled){
        const form=node('form',null,inviteBox);
        const seats=field('准入名额',1,form,'number'),days=field('有效期（天）',7,form,'number');
        seats.min=days.min='1'; seats.max='1000'; days.max='365'; seats.required=days.required=true;
        const submit=node('button','签发五位邀请码',form);
        form.onsubmit=e=>{e.preventDefault();run(async()=>{
        const fresh=await api('/site/issue',{maxUses:Number(seats.value),days:Number(days.value)});invitePage=0;await openSite();
        $('site-secret').textContent='五位邀请码 '+fresh.code+' · 有效至 '+when(fresh.expires);
        },submit);};
    }
    node('p','共 '+invites.total+' 条，待兑换 '+invites.pending+' 条。新邀请码在客户端的服务连接密码输入框填写。',inviteBox);
    for(const row of invites.rows){
        const line=node('div',null,inviteBox),expired=row.expires<=Date.now();
        node('span',row.id.slice(0,8)+' · '+(row.revoked?'已撤销':row.uses>=row.max_uses?'已兑换':expired?'已过期':'待兑换')+' · 已用 '+row.uses+' / '+row.max_uses+' · '+when(row.expires)+' 到期 ',line);
        if(!row.revoked&&(row.used||!expired))button(row.used?'撤销本码及其连接':'撤销邀请码',async()=>{
            await api('/site/revoke',{id:row.id});$('site-secret').textContent='';await openSite();
        },line);
    }
    if(invitePage)button('上一页邀请码',()=>{invitePage--;return openSite();},inviteBox);
    if(invites.more)button('下一页邀请码',()=>{invitePage++;return openSite();},inviteBox);
}
$('site-open').onclick=()=>run(openSite);
$('site-back').onclick=()=>run(list);
