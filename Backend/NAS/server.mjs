import { administer } from '../Cloud/Session/albumAuthority.js';
import { storageSettings, setStorage } from '../Cloud/Session/albumSettings.js';
import { createServer } from 'node:http';
import { createServer as createSecureServer } from 'node:https';
import { readTransferClaims } from '../Cloud/transferSession.js';
import { mkdir, readFile } from 'node:fs/promises';
import { resolve, join as joinPath } from 'node:path';
import { pathToFileURL } from 'node:url';
import { previewInvitation, applyToAlbum, myApplications, members, changeMembers } from '../Cloud/Session/membership.js';
import { albums, create, join, requireMember, invite, items, upload, download } from '../Cloud/Session/albumService.js';
import { httpError } from '../Cloud/errors.js';
import { openAlbumDatabase } from './database.mjs';
import { getInstance, claimInstance, editInstance, instanceName } from '../Cloud/Session/instance.js';
import { downloadSettings } from '../Cloud/downloadLimits.js';
import { createDiskMedia } from './disk-media.mjs';
import { connectionPage, connectionHeaders } from '../Connection/page.mjs';
import { invitationPage } from './invitation.mjs';
import { createIdentityVerifier } from './identity.mjs';
import { albumWrites, photoMissing } from './album-writes.mjs';
import { operations, transaction } from './operations.mjs';
import { publicBudgets } from './rate-limit.mjs';
import { privateConsole } from './private-console.mjs';
import { siteConsole } from './site-console.mjs';
import { connectionGate } from './connection-gate.mjs';

const partsBase = '/friend-album-files';
const apiBase = '/friend-albums';
const uuid = /^[a-f\d]{8}(?:-[a-f\d]{4}){3}-[a-f\d]{12}$/i;
const notFound = () => httpError(404, 'NOT_FOUND', '地址不存在');

async function body(req) {
    const chunks = [];
    let length = 0;
    for await (const chunk of req) {
        length += chunk.length;
        if (length > 32768) throw httpError(413, 'REQUEST_TOO_LARGE', '请求过大');
        chunks.push(chunk);
    }
    try {
        const input = JSON.parse(Buffer.concat(chunks).toString('utf8'));
        if (input && typeof input === 'object' && !Array.isArray(input)) return input;
    } catch { /* all invalid JSON uses one API response */ }
    throw httpError(400, 'INVALID_INPUT', '请输入有效的 JSON 对象');
}

function transferAction(tail, method) {
    if (tail.length === 1 && tail[0] === 'status' && method === 'GET') return 'status';
    if (tail.length === 1 && tail[0] === 'complete' && method === 'POST') return 'complete';
    if (tail.length === 2 && tail[0] === 'files' && method === 'GET') return 'file';
    if (tail.length === 3 && tail[1] === 'parts' && /^\d+$/.test(tail[2]) && method === 'PUT') return 'part';
    throw notFound();
}

async function albumRequest(env, member, invitationBase, path, url, req,input) {
    const db = env.CLOUDSTORAGE_DB;
    const describeAlbum = album => ({ ...album, ...env.writes.describe(album.id, member) });
    if (!path.length) {
        if (req.method === 'GET') return (await albums(db, member)).filter(album => env.ops.active(album.id))
            .map(album => ({ ...album, ...env.writes.describe(album.id, member) }));
        if (req.method === 'POST') return describeAlbum(await create(db, member, input));
    }
    if (path.length === 1 && path[0] === 'join' && req.method === 'POST')
        return describeAlbum(await join(db, member, input.invitation));
    if (path.length === 1 && path[0] === 'invitation' && req.method === 'POST')
        return previewInvitation(db, member, input.invitation);
    if (path.length === 1 && path[0] === 'applications') {
        if (req.method === 'GET') return myApplications(db, member);
        if (req.method === 'POST') return applyToAlbum(db, member, input);
    }
    if (path[0] === 'instance') {
        if (path.length === 1 && req.method === 'GET') return getInstance(env, member);
        if (path.length === 1 && req.method === 'PATCH') return editInstance(env, member, input);
        if (path.length === 2 && path[1] === 'claim' && req.method === 'POST') return claimInstance(env, member, input);
        throw notFound();
    }
    const [albumID, operation, itemID, name] = path;
    if (!uuid.test(albumID)) throw notFound();
    if (path.length === 3 && operation === 'members' && itemID === 'me' && req.method === 'GET')
        return env.writes.describe(albumID, member);
    if (path.length === 4 && operation === 'items' && req.method === 'POST') {
        try { return await download(env, member, albumID, itemID, name); }
        catch (error) {
            if (error.code === 'ALBUM_NOT_FOUND') {
                await requireMember(db, member, albumID);
                throw photoMissing();
            }
            throw error;
        }
    }
    const album = await requireMember(db, member, albumID);
    if (path.length === 2) {
        if (operation==='installation' && req.method==='POST') return env.ops.deviceProof(albumID,member,input);
        if (operation === 'download-settings' && req.method === 'GET') return downloadSettings(db, album, member);
        if (operation === 'download-settings' && req.method === 'PATCH') return downloadSettings(db, album, member, input);
        if (operation === 'authority' && req.method === 'POST')
            return administer(db,album,member,input,env.verifyProof);
        if (operation === 'storage' && req.method === 'GET') return storageSettings(db,album,member);
        if (operation === 'storage' && req.method === 'PATCH') return setStorage(db,album,member,input);
        if (operation === 'members') {
            if (req.method === 'GET') return members(db, album, member);
            if (req.method === 'POST') return changeMembers(db, album, member, input);
        }
        if (operation === 'invite' && ['GET','POST'].includes(req.method))
            return invite(db, album, member, req.method === 'POST', invitationBase);
        if (operation === 'items' && req.method === 'GET') {
            const revision = env.writes.currentRevision(albumID);
            return { ...await items(db, albumID, url.searchParams.get('after')), revision };
        }
        if (operation === 'uploads' && req.method === 'POST') return upload(env, member, albumID, input);
    }
    throw notFound();
}


function httpsOrigin(value, variable) {
    let url;
    try { url = new URL(value); } catch {}
    if (!url || url.protocol !== 'https:' || url.username || url.password || url.pathname !== '/' || url.search || url.hash)
        throw new Error(variable + ' must be an HTTPS origin, e.g. https://albums.example.com');
    return url.origin;
}

export async function createNASServer({ publicOrigin, dataDir, mode = 'feedmebro', verifyIdentity, authOrigin,
                                        name = '我的 NAS 相册', totalGiB = 50, appleAppID, adminOrigin, publicTLSDir }) {
    publicOrigin = httpsOrigin(publicOrigin, 'PUBLIC_ORIGIN');
    if (!['device', 'feedmebro', 'selfhosted'].includes(mode)) throw new Error('Invalid AUTH_MODE');
    if (mode === 'selfhosted') authOrigin = httpsOrigin(authOrigin, 'AUTH_ORIGIN');
    if (!name.trim() || name.length > 80 || !Number.isFinite(Number(totalGiB)) || Number(totalGiB) <= 0)
        throw new Error('Invalid album name or storage quota');
    if (appleAppID && !/^[A-Z0-9]{10}\.[a-zA-Z0-9-]+(?:\.[a-zA-Z0-9-]+)+$/.test(appleAppID))
        throw new Error('APPLE_APP_ID must be TEAMID.bundle.identifier');
    const identity = verifyIdentity ?? createIdentityVerifier({ mode, publicOrigin, authOrigin });
    const folder = resolve(dataDir);
    const timeouts = { requestTimeout: 300_000, headersTimeout: 30_000 };
    let httpsServer;
    if (publicTLSDir) {
        const [cert, key] = await Promise.all(['fullchain.pem','privkey.pem'].map(file => readFile(joinPath(publicTLSDir,file))));
        httpsServer = createSecureServer({ ...timeouts, cert, key, minVersion:'TLSv1.2', handshakeTimeout:10000 });
    }
    await mkdir(folder, { recursive: true, mode: 0o700 });
    const db = openAlbumDatabase(folder);
    const env = { verifyProof:mode === 'device' ? null : createIdentityVerifier({mode,publicOrigin,authOrigin}), INSTANCE_ACCOUNTS: mode !== 'device', FRIEND_ALBUM_NAME: name, CLOUDSTORAGE_DB: db, CLOUDSTORAGE_TRANSFER_SECRET: db.transferKey, FRIEND_ALBUM_TOTAL_GIB: Number(totalGiB) };
    const ops=operations(db,folder,mode,Number(totalGiB));
    const writes = albumWrites(db, ops, transaction);
    const media = createDiskMedia(env, joinPath(folder, 'media'), ops);
    const admission=connectionGate(db.sqlite,db.transferKey);
    const site=siteConsole(db.sqlite,ops,admission,{name,mode,totalGiB:Number(totalGiB),publicTLS:!!httpsServer});
    const budget=publicBudgets();
    let admin;
    try {
        if (httpsServer && !admission.required()) throw new Error('Enable the service connection password before publishing HTTPS on a legacy instance');
        if(adminOrigin) {
            adminOrigin=httpsOrigin(adminOrigin,'ADMIN_ORIGIN');
            if(new URL(adminOrigin).hostname===new URL(publicOrigin).hostname) throw new Error('Use a separate private admin hostname');
            admin=await privateConsole(db.sqlite,ops,folder,adminOrigin,body,admission,site);
        }
    } catch(error){ db.close(); throw error; }
    const invitationBase = publicOrigin + '/a';
    const discovery = { service: 'friend-album', version: 1, name, storage: 'NAS 本地磁盘',
        capabilities: { dissolveAlbum: true, deletePhoto: true, leaveAlbum: true },
        transferBaseURL: publicOrigin + partsBase, invitationBaseURL: invitationBase,
        ...(mode !== 'device' ? { installationProof: 1 } : {}),
        ...(mode === 'feedmebro' ? { authentication: 'feedmebro-v1' } : {}),
        ...(mode === 'selfhosted' ? { authentication: 'album-account-v1', authenticationBaseURL: authOrigin } : {}) };

    async function dispatch(req, res) {
        const incoming = new URL(req.url, 'http://localhost');
        const path = incoming.pathname.replace(/\/$/, '');
        if (req.method === 'GET') {
            if (path === '' || path === apiBase + '/connect') {
                res.writeHead(200, connectionHeaders).end(connectionPage(publicOrigin + apiBase, await instanceName(db, name)));
                return;
            }
            if (path === apiBase + '/server-info') return { ...discovery,...(admission.required()?{connectionPassword:1}:{}),name: await instanceName(db, name) };
            if (path === partsBase + '/server-info') return { service: 'friend-album-transfer', version: 1 };
            if (path === '/.well-known/apple-app-site-association' && appleAppID)
                return { applinks: { details: [{ appIDs: [appleAppID], components: [{ '/': '/a/*' }] }] } };
            if (path.startsWith('/a/') && uuid.test(path.slice(3))) {
                res.writeHead(200, { 'Content-Type': 'text/html; charset=utf-8', 'Referrer-Policy': 'no-referrer',
                    'Content-Security-Policy': "default-src 'none'; style-src 'unsafe-inline'; frame-ancestors 'none'; base-uri 'none'" }).end(invitationPage(publicOrigin, path.slice(3)));
                return;
            }
        }
        const segments = path.slice(1).split('/');
        const [base,...route] = segments;
        if ('/' + base === apiBase) {
            const peer=req.socket.remoteAddress??'local';
            if(route.length===1 && route[0]==='connection' && req.method==='POST'){
                return budget('connect',peer,60,async()=>admission.exchange((await body(req)).password,peer));
            }
            admission.check(req.headers['x-twelve-connection']);
            const member=await budget('identity',peer,60,()=>identity(req.headers.authorization),true);
            site.check(member);
            // Several POST routes (ticket issuance, invite reset) intentionally have no JSON body.
            const input=['POST','PATCH'].includes(req.method) && (req.headers['transfer-encoding']||Number(req.headers['content-length'])>0)
                ? await body(req) : {};
            const first=route[0], id=uuid.test(first)?first:!route.length && req.method==='POST' && typeof input.id==='string'?input.id:
                ['applications','invitation','join'].includes(first)?ops.invitationID(input.invitation):null;
            if (req.method === 'DELETE' && uuid.test(first)) {
                const [, operation, target] = route;
                let action;
                if (route.length === 1) action = 'dissolved';
                if (route.length === 3 && operation === 'photos' && uuid.test(target)) action = 'deleted';
                if (route.length === 3 && operation === 'members' && target === 'me') action = 'left';
                if (!action) throw notFound();
                admission.check(req.headers['x-twelve-connection']);
                site.check(member);
                const receipt = writes.write(member, first, target, action, incoming.pathname + incoming.search, req);
                sweep();
                return receipt;
            }
            const work=()=>ops.guard(id,req,async ()=>{
                admission.check(req.headers['x-twelve-connection']);
                site.check(member);
                const scoped={...env,ops,writes,CLOUDSTORAGE_TRANSFER_SECRET:admission.transferKey(id?ops.key(id):env.CLOUDSTORAGE_TRANSFER_SECRET),
                    verifyProof:env.verifyProof?async (...args)=>{
                        const verified = await budget('authority',peer,10,()=>env.verifyProof(...args),true);
                        if (!ops.active(id)) throw httpError(404, 'ALBUM_NOT_FOUND', '相册不可用');
                        return verified;
                    }:null};
                const result=await albumRequest(scoped,member,invitationBase,route,incoming,req,input);
                if (route.length === 3 && route[1] === 'members' && route[2] === 'me' && req.method === 'GET')
                    res.setHeader('ETag', result.membershipETag);
                site.seen(member);
                if(mode==='device' && id) ops.seen(id,member,member);
                if(req.method==='GET' && (!route.length||first==='applications') && Array.isArray(result))
                    return result.filter(row=>ops.active(row.id));
                return result;
            });
            if(req.method==='POST' && route.join('/')==='instance/claim') return budget('claim',peer,5,work);
            if(req.method==='POST' && ['applications','invitation','join'].includes(first)) return budget('invitation',peer,60,work);
            if(req.method==='POST' && !route.length) return budget('create',peer,20,work);
            if(route[1]==='installation') return budget('installation',peer,240,work);
            return work();
        }
        if ('/' + base !== partsBase) throw notFound();
        const [album, id, ...tail] = route;
        if (!uuid.test(album) || !uuid.test(id)) throw notFound();
        const key = () => admission.transferKey(ops.key(album, ops.legacyDissolved(album)));
        const secret = key();
        const claims = await readTransferClaims(req.headers.authorization, { ...env, CLOUDSTORAGE_TRANSFER_SECRET: secret });
        const checkTicket = () => {
            site.check(claims.sub);
            if (claims.exp <= Date.now() / 1000 || secret !== key())
                throw httpError(401, 'TRANSFER_UNAUTHORIZED', '传输凭证无效或已过期');
        };
        checkTicket();
        return ops.guard(album, req, () =>
            media.handle(transferAction(tail, req.method), claims, album, id, tail, req, res, checkTicket));
    }

    const active = new Set();
    function publicRequest(req, res) {
        res.setHeader('Cache-Control', 'no-store');
        res.setHeader('X-Content-Type-Options', 'nosniff');
        const reply = dispatch(req, res).then(result => {
            if (result !== undefined && !res.destroyed) res.writeHead(200, { 'Content-Type': 'application/json' }).end(JSON.stringify(result));
        }).catch(error => {
            if (res.headersSent || res.destroyed) { res.destroy(); return; }
            if (error.retryAfter) res.setHeader('Retry-After', String(error.retryAfter));
            const status = error.status || 500;
            if (status === 500) console.error('NAS request failed:', error.code || error.name);
            const message = status === 500 ? 'NAS 服务暂时不可用' : error.message;
            res.writeHead(status, { 'Content-Type': 'application/json' }).end(JSON.stringify({ error: message, code: error.status ? error.code : 'INTERNAL_ERROR' }));
        }).finally(() => active.delete(reply));
        active.add(reply);
    }
    const server = createServer(timeouts, publicRequest);
    httpsServer?.on('request', publicRequest);
    let cleaning;
    function sweep() {
        if (!cleaning) cleaning = Promise.resolve().then(() => writes.prune())
            .then(() => media.sweep()).then(() => ops.purge())
            .catch(error => console.error('NAS cleanup failed:', error.code || error.name))
            .finally(() => { cleaning = undefined; });
    }
    sweep();
    const timer = setInterval(sweep, 30 * 60_000).unref();
    return { server, httpsServer, async close() {
        clearInterval(timer);
        if(admin) await admin.close();
        await Promise.all([server,httpsServer].filter(s=>s?.listening).map(s=>new Promise(resolve=>s.close(resolve))));
        await Promise.allSettled([...active, cleaning]);
        db.close();
    } };
}

if (process.argv[1] && pathToFileURL(resolve(process.argv[1])).href === import.meta.url) {
    process.umask(0o077);
    const nas = await createNASServer({ publicOrigin: process.env.PUBLIC_ORIGIN, adminOrigin:process.env.ADMIN_ORIGIN, publicTLSDir:process.env.PUBLIC_TLS_DIR, dataDir: process.env.DATA_DIR || './data',
        mode: process.env.AUTH_MODE ?? 'feedmebro', authOrigin: process.env.AUTH_ORIGIN, name: process.env.ALBUM_NAME, totalGiB: process.env.TOTAL_GIB, appleAppID: process.env.APPLE_APP_ID });
    const port = Number(process.env.PORT ?? 8787);
    if (nas.httpsServer) {
        nas.httpsServer.listen(Number(process.env.PUBLIC_TLS_PORT ?? 8443), process.env.PUBLIC_TLS_HOST || '127.0.0.1', () => {
            const { address, port } = nas.httpsServer.address();
            console.log('Twelve public HTTPS listening:', address, port);
        });
    }
    nas.server.listen(port, process.env.HOST || '127.0.0.1', () => {
        const { address, port: boundPort } = nas.server.address();
        console.log('Twelve NAS listening:', address, boundPort);
    });
    const stop = () => { nas.close().catch(() => { process.exitCode = 1; }); };
    process.once('SIGINT', stop);
    process.once('SIGTERM', stop);
}
