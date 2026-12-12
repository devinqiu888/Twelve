import { digest, grantRequest } from './grants.mjs';

export function accountRequest(request, db) {
    return grantRequest(request, {
        db,
        authenticate: async key => {
            if (!/^fac_[a-f0-9]{64}$/.test(key)) return null;
            const row = await db.prepare('SELECT id FROM album_accounts WHERE key_hash=? AND enabled=1')
                .bind(await digest(key)).first();
            return row?.id;
        },
        activeUser: id => db.prepare('SELECT id FROM album_accounts WHERE id=? AND enabled=1').bind(id).first(),
    });
}
