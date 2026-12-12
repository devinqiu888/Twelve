import { activityWindow } from './activity.js';

const day = 86400000;
const limit = 20;
const escape = text => String(text).replace(/[&<>"']/g, character =>
    ({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'})[character]);
const time = value => value == null ? '未知' : new Date(value).toISOString();
const categories = {
    original:'原件（含动态照片伴随视频）', derived:'缩略图',
    pending:'待完成上传已落成', deleting:'待清理', unknown:'归属未知',
};
const stateLabel = {active:'有效', paused:'有效 · 暂停加入', dissolved:'已解散'};
const numbers = (bytes,objects) => `${bytes.toLocaleString('zh-CN')} 字节 / ${objects.toLocaleString('zh-CN')} 对象`;

function usage(rows) {
    const known = rows.filter(row => Object.hasOwn(categories,row.category) && row.category !== 'unknown');
    const total = field => known.reduce((sum,row) => sum+row[field],0);
    const largest = Math.max(1,...rows.map(row => row.bytes));
    const detail = Object.entries(categories).map(([category,label]) => {
        const row = rows.find(entry => entry.category === category);
        return `<li>${label} ${numbers(row?.bytes ?? 0,row?.objects ?? 0)}<meter aria-label="${label}字节" min="0" max="${largest}" value="${row?.bytes ?? 0}"></meter></li>`;
    }).join('');
    return `<p>已归属实际用量 ${numbers(total('bytes'),total('objects'))}</p><ul>${detail}</ul>`;
}

function comparison(rows, checked) {
    if (!checked) return '<p>已就绪清单对账未知（尚无完成的对账快照）。</p>';
    const missing = rows.find(row => row.category === 'ready_missing');
    const mismatch = rows.find(row => row.category === 'ready_size_mismatch');
    return `<ul><li>已就绪清单缺件 ${numbers(missing?.bytes ?? 0,missing?.objects ?? 0)}（清单声明字节）</li>
        <li>已就绪尺寸不符 ${numbers(mismatch?.bytes ?? 0,mismatch?.objects ?? 0)}（绝对字节差合计）</li></ul>`;
}

function sizeLabel(bytes) {
    for (const [unit,scale] of [['TiB',2**40],['GiB',2**30],['MiB',2**20],['KiB',1024]]) {
        if (bytes >= scale) return (bytes/scale).toLocaleString('zh-CN',{maximumFractionDigits:2})+' '+unit;
    }
    return bytes+' 字节';
}

export async function albumOverview(db) {
    const album = await db.prepare(`SELECT COUNT(*) AS total,
        COUNT(CASE WHEN l.dissolved=1 THEN 1 END) AS dissolved,
        COUNT(CASE WHEN COALESCE(l.dissolved,0)=0 AND x.mode='paused' THEN 1 END) AS paused
        FROM friend_albums a LEFT JOIN friend_album_lifecycle l ON l.album_id=a.id
        LEFT JOIN friend_album_settings x ON x.album_id=a.id`).first();
    let storage;
    try {
        const [job,totals,largest] = await db.batch([
            db.prepare('SELECT published,published_finished,failed FROM official_storage_job WHERE id=1'),
            db.prepare(`SELECT category,bytes,objects FROM official_storage_totals WHERE album='*'
                AND generation=(SELECT published FROM official_storage_job WHERE id=1)`),
            db.prepare(`SELECT a.title,SUM(t.bytes) AS bytes FROM official_storage_albums a
                JOIN official_storage_totals t ON t.generation=a.generation AND t.album=a.album
                WHERE a.generation=(SELECT published FROM official_storage_job WHERE id=1)
                GROUP BY a.album,a.title ORDER BY bytes DESC,a.album LIMIT 5`),
        ]);
        const snapshot = job.results[0];
        storage = '<p>空间用量未知，尚无完成快照。</p>';
        if (snapshot?.published != null) {
            const bytes = totals.results.reduce((sum,row)=>sum+row.bytes,0);
            const objects = totals.results.reduce((sum,row)=>sum+row.objects,0);
            const rows = largest.results.map(row=>`<tr><th scope="row">${escape(row.title)}</th><td>${sizeLabel(row.bytes)}</td></tr>`).join('');
            const stamp = new Date(snapshot.published_finished).toLocaleString('zh-CN',{timeZone:'Asia/Shanghai',hour12:false});
            storage = `<p><strong>${sizeLabel(bytes)}</strong> · ${objects} 个已落成对象，含归属未知对象，不含上传中的分片。</p>
                <p>最近扫描完成于北京时间 ${stamp}。${snapshot.failed != null ? '最新刷新失败。' : ''}
                ${Date.now()-snapshot.published_finished>3600000 ? '快照已超过一小时。' : ''}</p>
                ${rows ? '<table><caption>占用空间最多的相册（最多 5 本）</caption><thead><tr><th>相册</th><th>已扫描用量</th></tr></thead><tbody>'+rows+'</tbody></table>' : ''}`;
        }
    } catch {
        storage = '<p>暂时无法读取空间快照。</p>';
    }
    return `<section><h2>相册与空间</h2><p><strong>${album.total-album.dissolved} 本现有相册</strong> · 其中 ${album.paused} 本暂停加入 · 另有 ${album.dissolved} 本已解散</p>${storage}</section>`;
}

export async function activityOverview(db,now=Date.now(),selfHosted=false) {
    const [activity,sources] = await db.batch([
        db.prepare(`SELECT
            (SELECT COUNT(*) FROM official_activity WHERE last_seen>? AND last_seen<=?) AS recent,
            (SELECT COUNT(*) FROM official_activity WHERE last_seen>? AND last_seen<=?) AS hour,
            (SELECT COUNT(*) FROM official_activity WHERE last_seen>? AND last_seen<=?) AS day,
            (SELECT COUNT(*) FROM official_activity WHERE last_seen>? AND last_seen<=?) AS week,
            ${selfHosted ? '(SELECT COUNT(*) FROM site_identities)' : '(SELECT COUNT(member) FROM friend_album_device_seats)'} AS seats`)
            .bind(now-300000,now,now-3600000,now,now-day,now,now-activityWindow,now),
        db.prepare('SELECT COUNT(*) AS sources, MAX(first_seen) AS since FROM official_activity_sources'),
    ]);
    const counts = activity.results[0];
    const coverage = sources.results[0];
    const periods = [['最近 5 分钟',300000,counts.recent],['最近 1 小时',3600000,counts.hour],
        ['过去 24 小时',day,counts.day],['过去 7 天',activityWindow,counts.week]];
    const rows = periods.map(([label,duration,count]) => {
        const status = !coverage.sources ? '采集尚无记录' :
            coverage.sources < 2 || coverage.since > now-duration ? '覆盖不全' : '已覆盖';
        const value = coverage.sources ? count : '未知';
        const bar = coverage.sources ? `<meter min="0" max="${Math.max(1,counts.week)}" value="${count}" aria-label="${label}活跃设备"></meter>` : '';
        return `<tr><th scope="row">${label}</th><td><strong>${value}</strong>${bar}</td><td>${status}</td></tr>`;
    }).join('');
    const stamp = new Date(now).toLocaleString('zh-CN',{timeZone:'Asia/Shanghai',hour12:false});
    return `<section><h2>活跃设备</h2><p>截至北京时间 ${stamp} · ${selfHosted?'已记录身份':'已占准入席位'} ${counts.seats}</p>
        <table><thead><tr><th scope="col">统计时段</th><th scope="col">活跃设备数</th><th scope="col">采集覆盖</th></tr></thead>
        <tbody>${rows}</tbody></table><p>各时段按设备凭证去重，包含应用自动发起的成功业务请求。同一人的多台设备分别计数。</p></section>`;
}

export async function statisticsPage(db, url, now = Date.now(),selfHosted=false) {
    const after = url.searchParams.get('after') ?? '';
    if (after && !/^[a-f0-9-]{36}$/i.test(after)) return {status:400, body:'<p>分页参数无效。</p>'};
    const [snapshot, albums, totals] = await db.batch([
        db.prepare('SELECT published,published_started,published_finished,failed FROM official_storage_job WHERE id=1'),
        db.prepare(`SELECT album,title,state FROM official_storage_albums
            WHERE generation=(SELECT published FROM official_storage_job WHERE id=1) AND album>?
            ORDER BY album LIMIT ?`).bind(after,limit+1),
        db.prepare(`WITH publication AS (SELECT published FROM official_storage_job WHERE id=1),
            albums AS (SELECT album FROM official_storage_albums WHERE generation=(SELECT published FROM publication)
                AND album>? ORDER BY album LIMIT ?),
            scope AS (SELECT album FROM albums UNION ALL SELECT '*' UNION ALL SELECT '')
            SELECT album,category,objects,bytes FROM official_storage_totals WHERE generation=(SELECT published FROM publication)
                AND album IN (SELECT album FROM scope)
            UNION ALL
            SELECT album,category,objects,bytes FROM official_storage_checks WHERE generation=(SELECT published FROM publication)
                AND album IN (SELECT album FROM scope)`).bind(after,limit),
    ]);
    const summary = await activityOverview(db,now,selfHosted);
    const job = snapshot.results[0];
    const navigation = '<p><a href="/">返回邀请管理</a></p>';
    const storage = '<h2>相册存储</h2><p>来源为'+(selfHosted?'本实例':'官方')+' R2 成品对象和 D1 媒体状态。采集期间上传和清理可改变对象，结果为扫描期观测值。缺件和尺寸对账覆盖扫描前已记录、复核时仍为已就绪且声明尺寸有效且未变的组件。</p><p>暂存分片实际字节未知。</p>';
    if (job?.published == null) return {body:summary+storage+'<p>实际用量未知（尚无完成快照）。</p>'+navigation};
    const byAlbum = new Map();
    for (const row of totals.results) {
        const entries = byAlbum.get(row.album) ?? [];
        entries.push(row);
        byAlbum.set(row.album,entries);
    }
    const entries = albums.results.slice(0,limit);
    const unassigned = byAlbum.get('')?.[0];
    const all = byAlbum.get('*') ?? [];
    const checked = all.some(row => row.category === 'ready_baseline');
    const result = `<p>扫描 ${time(job.published_started)} 至 ${time(job.published_finished)}。</p>`+
        (job.failed != null ? '<p>最新刷新失败，显示上一次完成快照。</p>' : '')+
        (now-job.published_finished > 3600000 ? '<p>最新完成快照距今已超过 1 小时。</p>' : '')+
        usage(all)+comparison(all,checked)+
        `<p>其中无法关联相册 ${numbers(unassigned?.bytes ?? 0,unassigned?.objects ?? 0)}</p>`+
        entries.map(({album,title,state}) =>
            `<section><h3>${escape(title)}</h3><p>${stateLabel[state]}</p>${usage(byAlbum.get(album) ?? [])}${comparison(byAlbum.get(album) ?? [],checked)}</section>`).join('');
    const next = albums.results.length > limit
        ? `<p><a href="/statistics?after=${encodeURIComponent(entries.at(-1).album)}">下一页</a></p>` : '';
    return {body:summary+storage+result+next+navigation};
}
