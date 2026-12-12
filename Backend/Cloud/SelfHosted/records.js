const pageSize = 25;
export const escape = value => String(value).replace(/[&<>"']/g, c =>
    ({'&':'&amp;', '<':'&lt;', '>':'&gt;', '"':'&quot;', "'":'&#39;'})[c]);
export const stamp = value => value ? new Date(value).toLocaleString('zh-CN', {timeZone:'Asia/Shanghai',hour12:false}) : '—';
const ref = value => value ? escape(value.slice(0, 8)) : '—';
const sections = {
    albums: {
        title:'相册明细', placeholder:'相册名称或编号', filters:{active:'开放加入',paused:'暂停加入',dissolved:'已解散'},
        columns:['相册','编号','状态','所有者编号','成员','待审批','就绪媒体','创建时间'],
        source:`SELECT a.id,a.title,a.owner,a.created,CASE WHEN l.dissolved=1 THEN 'dissolved'
            WHEN x.mode='paused' THEN 'paused' ELSE 'active' END AS status,
            (SELECT COUNT(*) FROM friend_album_members m WHERE m.album_id=a.id) AS members,
            (SELECT COUNT(*) FROM friend_album_applications p WHERE p.album_id=a.id AND p.status='pending') AS pending,
            (SELECT COUNT(*) FROM friend_album_media f WHERE f.album_id=a.id AND f.state='ready') AS media
            FROM friend_albums a LEFT JOIN friend_album_settings x ON x.album_id=a.id
            LEFT JOIN friend_album_lifecycle l ON l.album_id=a.id`,
        order:'created DESC,id', search:'(instr(lower(title),lower(?))>0 OR instr(id,?)=1)',
        row:r=>[`<a href="/manage/album?id=${encodeURIComponent(r.id)}">${escape(r.title)}</a>`,ref(r.id),sections.albums.filters[r.status],ref(r.owner),r.members,r.pending,r.media,stamp(r.created)],
    },
};

export const recordsNav = '';
export async function recordsPage(db, kind, url) {
    if (!Object.hasOwn(sections,kind)) return {status:404,body:'页面不存在'};
    const section = sections[kind];
    const q = (url.searchParams.get('q') ?? '').trim();
    const filter = url.searchParams.get('status') ?? '';
    const page = url.searchParams.get('page') ?? '1';
    if (!/^[1-9]\d{0,8}$/.test(page) || (filter && !Object.hasOwn(section.filters,filter)) || q.length>100)
        return {status:400,body:recordsNav+'<p>筛选或分页参数无效。</p>'};
    const invite=url.searchParams.get('invite');
    if(invite!==null && (kind!=='devices' || !/^[a-f0-9]{64}$/.test(invite)))
        return {status:400,body:recordsNav+'<p>邀请码编号无效。</p>'};
    const conditions = [];
    const values = kind==='invites' ? [Date.now()] : [];
    if (invite) { conditions.push('invite=?'); values.push(invite); }
    if (filter) { conditions.push('status=?'); values.push(filter); }
    if (q) {
        conditions.push(section.search);
        values.push(q.toLowerCase());
        if (kind==='albums') values.push(q.toLowerCase());
    }
    const from = ' FROM ('+section.source+')'+(conditions.length ? ' WHERE '+conditions.join(' AND ') : '');
    const [count, records] = await db.batch([
        db.prepare('SELECT COUNT(*) AS n'+from).bind(...values),
        db.prepare('SELECT *'+from+' ORDER BY '+section.order+' LIMIT ? OFFSET ?')
            .bind(...values,pageSize,(Number(page)-1)*pageSize),
    ]);
    const total = count.results[0].n;
    const options = Object.entries(section.filters).map(([value,label])=>
        `<option value="${value}"${value===filter ? ' selected' : ''}>${label}</option>`).join('');
    const link = (n,label) => `<a href="?${escape(new URLSearchParams({q,status:filter,page:String(n),...(invite ? {invite} : {})}))}">${label}</a>`;
    const rows = records.results.map(row=>'<tr>'+section.row(row).map(v=>'<td>'+v+'</td>').join('')+'</tr>').join('');
    return {heading:section.title,body:recordsNav+
        `<form method="get">${invite ? `<input type="hidden" name="invite" value="${invite}"><p>邀请码 ${ref(invite)} 的设备 · <a href="/records/devices">全部设备</a></p>` : ''}<label>${section.placeholder} <input name="q" maxlength="100" value="${escape(q)}"></label>
        <label>状态 <select name="status"><option value="">全部</option>${options}</select></label> <button>查询</button></form>
        <p>共 ${total} 条 · 第 ${page} 页 · 北京时间</p>`+
        (rows ? '<div class="scroll"><table><thead><tr>'+section.columns.map(c=>'<th scope="col">'+c+'</th>').join('')+
            '</tr></thead><tbody>'+rows+'</tbody></table></div>' : '<p>没有符合条件的记录。</p>')+
        `<p>${Number(page)>1 ? link(Number(page)-1,'上一页') : ''} ${Number(page)*pageSize<total ? link(Number(page)+1,'下一页') : ''}</p>`};
}
