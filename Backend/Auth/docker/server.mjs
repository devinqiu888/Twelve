import { createServer } from 'node:http';
import { accountRequest } from '../shared/accounts.mjs';
import { openAuthDatabase } from './database.mjs';

process.umask(0o077);
const db = openAuthDatabase(process.env.DATA_DIR || './data');
const limit = 4096;
const server = createServer({ requestTimeout: 15000, headersTimeout: 10000 }, async (req, res) => {
    try {
        if (req.method === 'GET' && req.url === '/healthz') {
            db.prepare('SELECT 1').bind().first();
            res.writeHead(200, { 'Content-Type': 'text/plain', 'Cache-Control': 'no-store' }).end('ok');
            return;
        }
        const method = req.method;
        let body;
        if (method === 'POST') {
            const chunks = [];
            let size = 0;
            for await (const chunk of req.iterator({ destroyOnReturn: false })) {
                size += chunk.length;
                if (size > limit) {
                    res.writeHead(413, { Connection: 'close' }).end();
                    return;
                }
                chunks.push(chunk);
            }
            body = Buffer.concat(chunks);
        }
        const request = new Request(new URL(req.url, 'http://localhost'), {
            method, body, headers: { Authorization: req.headers.authorization || '' },
        });
        const reply = await accountRequest(request, db);
        res.writeHead(reply.status, Object.fromEntries(reply.headers)).end(Buffer.from(await reply.arrayBuffer()));
    } catch {
        if (!res.headersSent && !res.destroyed) {
            res.writeHead(500, { 'Content-Type': 'application/json', 'Cache-Control': 'no-store' })
                .end(JSON.stringify({ error: '认证服务暂时不可用' }));
        }
    }
});

server.listen(Number(process.env.PORT ?? 8788), process.env.HOST || '0.0.0.0', () => {
    console.log('Twelve Auth listening on port', server.address().port);
});
function stop() { server.close(() => db.close()); }
process.once('SIGINT', stop);
process.once('SIGTERM', stop);
