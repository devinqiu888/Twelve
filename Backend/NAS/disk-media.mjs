import { parseRangeHeader } from '../Cloud/Transfer/storage/rangeHeader.js';
import { createHash } from 'node:crypto';
import { createReadStream } from 'node:fs';
import { mkdir, open, rename, rm } from 'node:fs/promises';
import { dirname, join } from 'node:path';
import { pipeline } from 'node:stream/promises';
import { acquireDownload } from '../Cloud/downloadLimits.js';
import { status } from '../Cloud/Transfer/transfers.js';
import { httpError } from '../Cloud/errors.js';

import { mediaSnapshot } from '../Cloud/Session/membership.js';
import { albumMissing, membershipChanged, photoMissing } from './album-writes.mjs';

const partSize = 8 * 1024 ** 2;
const conflict = () => httpError(409, 'UPLOAD_CHANGED', '上传状态已变化，请重试');
const incomplete = () => httpError(409, 'MISSING_PARTS', '原件尚未全部上传');

function component(row, name) {
    if (!Object.hasOwn(row.components, name)) throw httpError(404, 'NO_COMPONENT', '原件组件不存在');
    return row.components[name];
}

async function syncDirectory(path) {
    const handle = await open(path, 'r');
    try { await handle.sync(); } finally { await handle.close(); }
}

// These directories use server-validated UUIDs and manifest roles. User filenames stay in metadata.
export function createDiskMedia(env, root, ops) {
    const db = env.CLOUDSTORAGE_DB;
    const pending = new Map();
    const directory = row => join(root, row.album_id, row.id);
    function serial(album, id, action) {
        const key = album + '/' + id;
        const previous = pending.get(key) ?? Promise.resolve();
        const current = previous.catch(() => {}).then(action);
        pending.set(key, current);
        return current.finally(() => { if (pending.get(key) === current) pending.delete(key); });
    }

    async function put(row, name, number, req) {
        const info = component(row, name);
        if (row.state !== 'pending') throw conflict();
        const expected = Math.min(partSize, info.size - (number - 1) * partSize);
        if (!Number.isSafeInteger(number) || number < 1 || expected <= 0 || Number(req.headers['content-length']) !== expected)
            throw httpError(400, 'PART_SIZE', '分片大小不匹配');
        const parts = join(directory(row), '.parts');
        const firstCreated = await mkdir(parts, { recursive: true });
        if (firstCreated) {
            // Make every new directory entry durable before acknowledging its first part in SQLite.
            for (let path = parts; ; path = dirname(path)) {
                await syncDirectory(dirname(path));
                if (path === firstCreated) break;
            }
        }
        // The lock excludes concurrent requests and the fixed temporary name is safe to reuse after a crash.
        const tmp = join(parts, 'receiving');
        const handle = await open(tmp, 'w', 0o600);
        try {
            let bytes = 0;
            const hash = createHash('sha256');
            for await (const chunk of req) {
                bytes += chunk.length;
                if (bytes > expected) throw httpError(400, 'PART_SIZE', '分片大小不匹配');
                hash.update(chunk);
                await handle.writeFile(chunk);
            }
            if (bytes !== expected) throw httpError(400, 'PART_SIZE', '分片不完整');
            await handle.sync();
            await rename(tmp, join(parts, name + '.' + number));
            await syncDirectory(parts);
            db.prepare('INSERT INTO friend_album_parts VALUES(?,?,?,?,?) ON CONFLICT(album_id,item,component,number) DO UPDATE SET etag=excluded.etag')
                .bind(row.album_id, row.id, name, number, hash.digest('hex')).run();
        } finally {
            await handle.close();
            await rm(tmp, { force: true });
        }
    }

    async function finish(row, authorize) {
        if (row.state === 'ready') return;
        const folder = directory(row);
        const uploaded = (await status(db, row)).parts;
        for (const [name, info] of Object.entries(row.components)) {
            const numbers = uploaded[name];
            if (numbers.length !== Math.ceil(info.size / partSize) || numbers.some((n, i) => n !== i + 1)) throw incomplete();
        }
        for (const [name, info] of Object.entries(row.components)) {
            const hash = createHash('sha256');
            const temp = join(folder, '.assembling');
            const handle = await open(temp, 'w', 0o600);
            try {
                for (const n of uploaded[name]) {
                    for await (const bytes of createReadStream(join(folder, '.parts', name + '.' + n))) {
                        hash.update(bytes);
                        await handle.writeFile(bytes);
                    }
                }
                if (hash.digest('hex') !== info.sha256)
                    throw httpError(422, 'INTEGRITY_ERROR', '原件校验失败，请重新上传对应组件');
                await handle.sync();
                await rename(temp, join(folder, name));
            } finally {
                await handle.close();
                await rm(temp, { force: true });
            }
        }
        await syncDirectory(folder);
        authorize();
        db.prepare("UPDATE friend_album_media SET state='ready' WHERE album_id=? AND id=?").bind(row.album_id, row.id).run();
        await discardParts(row);
    }

    async function discardParts(row) {
        await rm(join(directory(row), '.parts'), { recursive: true, force: true });
        db.prepare('DELETE FROM friend_album_parts WHERE album_id=? AND item=?').bind(row.album_id, row.id).run();
    }

    async function send(row, name, claims, req, res, authorize) {
        const info = component(row, name);
        const range = parseRangeHeader(req.headers.range, info.size);
        if (range === false) {
            res.writeHead(416, { 'Content-Range': 'bytes */' + info.size }).end();
            return;
        }
        const headers = {
            'Content-Type': name === 'thumbnail' ? 'image/jpeg' : 'application/octet-stream',
            'Content-Length': range ? range.end - range.start + 1 : info.size,
            'Cache-Control': 'private, no-store', 'Accept-Ranges': 'bytes', ETag: '"' + info.sha256 + '"'
        };
        if (range) headers['Content-Range'] = 'bytes ' + range.start + '-' + range.end + '/' + info.size;
        const lease = await acquireDownload(db, row.album_id, claims.sub, row.id, name);
        let file;
        try {
            authorize();
            try { file = await open(join(directory(row), name), 'r'); }
            catch (error) {
                authorize();
                if (error.code === 'ENOENT') throw photoMissing();
                throw error;
            }
            if ((await file.stat()).size !== info.size) throw new Error('Stored component size mismatch');
            // Authorize at the response boundary. An open descriptor survives unlink during a stream.
            authorize();
            const source = file.createReadStream({ ...range, autoClose: false });
            res.writeHead(range ? 206 : 200, headers);
            if (lease) {
                await pipeline(source, async function* (chunks) {
                    for await (const chunk of chunks) {
                        await lease.heartbeat();
                        yield chunk;
                    }
                }, res);
            } else { await pipeline(source, res); }
        } finally {
            try { await file?.close(); } finally { await lease?.release(); }
        }
    }

    async function sweep() {
        const queue = db.prepare('SELECT album,photo FROM nas_photo_cleanup LIMIT 100').all().results;
        for (const { album, photo } of queue) await serial(album, photo, async () => {
            await rm(join(root, album, photo), { recursive: true, force: true });
            db.batch([
                db.prepare('DELETE FROM friend_album_parts WHERE album_id=? AND item=?').bind(album, photo),
                db.prepare('DELETE FROM friend_album_transfers WHERE album_id=? AND item=?').bind(album, photo),
                db.prepare('DELETE FROM nas_photo_cleanup WHERE album=? AND photo=?').bind(album, photo)
            ]);
        });
        // A crash after publishing but before unlinking chunks leaves the ready item readable.
        const rows = db.prepare(`SELECT m.album_id,m.id FROM friend_album_media m
            WHERE (m.state='pending' AND m.created<?) OR (m.state='ready' AND EXISTS (
            SELECT 1 FROM friend_album_parts p WHERE p.album_id=m.album_id AND p.item=m.id)) LIMIT 100`)
            .bind(Date.now()-86400000).all().results;
        for (const entry of rows) await serial(entry.album_id, entry.id, async () => {
            const row = db.prepare('SELECT * FROM friend_album_media WHERE album_id=? AND id=?').bind(entry.album_id, entry.id).first();
            if (!row) return;
            if (row.state === 'ready') return discardParts(row);
            await rm(directory(row), { recursive: true, force: true });
            db.batch([
                db.prepare('DELETE FROM friend_album_parts WHERE album_id=? AND item=?').bind(row.album_id, row.id),
                db.prepare("DELETE FROM friend_album_media WHERE album_id=? AND id=? AND state='pending'").bind(row.album_id, row.id)
            ]);
        });
    }

    return {
        sweep,
        async handle(action, claims, album, id, tail, req, res, checkTicket) {
            const download = action === 'file';
            function authorize() {
                checkTicket();
                if (!ops.active(album) || !db.prepare('SELECT 1 FROM friend_albums WHERE id=?').bind(album).first())
                    throw albumMissing();
                if (claims.album !== album || claims.item_id !== id ||
                    claims.action !== (download ? 'friend-download' : 'friend-upload') ||
                    download && claims.component !== tail[1])
                    throw httpError(403, 'TRANSFER_FORBIDDEN', '传输会话与相册不符');
                const row = mediaSnapshot(db, album, claims.sub, id);
                if (!row?.activeMember || row.grantID !== claims.grantID) throw membershipChanged();
                if (download ? claims.component !== 'thumbnail' && row.access === 'view' : row.access !== 'contribute')
                    throw membershipChanged();
                if (!row.id || row.state === 'deleted' || row.state === 'deleting' || download && row.state !== 'ready')
                    throw photoMissing();
                if (!download && row.author !== claims.sub)
                    throw httpError(403, 'TRANSFER_FORBIDDEN', '传输会话与相册不符');
                if (row.state === 'pending' && row.created <= Date.now() - 86400000)
                    throw httpError(410, 'UPLOAD_EXPIRED', '上传已超过 24 小时，请重新选择原件');
                return { ...row, components: JSON.parse(row.manifest) };
            }
            if (download) return send(authorize(), tail[1], claims, req, res, authorize);
            return serial(album, id, async () => {
                const row = authorize();
                if (action === 'status') return status(db, row);
                if (action === 'part') await put(row, tail[0], Number(tail[2]), req);
                else await finish(row, authorize);
                return { ok: true };
            });
        }
    };
}
