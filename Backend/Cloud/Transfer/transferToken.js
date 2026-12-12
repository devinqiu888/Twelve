import { readTransferClaims } from '../transferSession.js';

export async function transferTokenMiddleware(c, next) {
    c.header('Cache-Control', 'private, no-store');
    c.header('X-Content-Type-Options', 'nosniff');
    const claims = await readTransferClaims(c.req.header('Authorization'), c.env);
    await c.env.checkSiteMember?.(claims.sub);
    c.set('transferToken', claims);
    await next();
}
