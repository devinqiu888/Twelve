import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import { test } from 'node:test';
import { Miniflare } from 'miniflare';
import worker from '../Backend/Auth/cloudflare/worker.mjs';
import { digest, randomKey } from '../Backend/Auth/shared/grants.mjs';
import { createIdentityVerifier } from '../Backend/NAS/identity.mjs';


test('self-hosted accounts issue NAS-bound grants for independent members and reject disabled accounts', async t => {
    const mf = new Miniflare({ modules:true, script:'export default {fetch(){return new Response()}}', d1Databases:['DB'] });
    t.after(() => mf.dispose());
    const db = await mf.getD1Database('DB');
    const sql = await readFile(new URL('../Backend/Auth/shared/schema.sql', import.meta.url),'utf8');
    await db.batch(sql.split(';').map(s=>s.trim()).filter(Boolean).map(s=>db.prepare(s)));
    const env = { DB:db };
    const publicOrigin = 'https://my-nas.example';
    const audience = publicOrigin + '/friend-albums';
    const user = crypto.randomUUID();
    const accountKey = randomKey('fac_');
    await db.prepare('INSERT INTO album_accounts(id,key_hash) VALUES (?,?)').bind(user, await digest(accountKey)).run();
    const mode = 'selfhosted';
    const authOrigin = 'https://accounts.example';
    const upstream = request => worker.fetch(request, env);
    const send = (path, key, target = audience, scope) => upstream(new Request(authOrigin+'/api/auth/friend-album/'+path,{
        method:'POST', headers:{Authorization:'Bearer '+key}, body:JSON.stringify({audience:target,scope}),
    }));
    const credential = accountKey;
    assert.equal((await send('session', 'invalid')).status,401);
    const response = await send('session',credential);
    assert.equal(response.status,200);
    const grant = await response.json();
    assert.match(grant.token,/^fa1\.[a-f0-9]{64}$/);
    assert.equal((await send('session',grant.token)).status,401);
    assert.equal((await send('verify',grant.token,'https://other.example/friend-albums')).status,401);
    const verify = createIdentityVerifier({mode,publicOrigin,authOrigin,fetchImpl:(url,opts)=>{
        assert.equal(new URL(url).origin,authOrigin);
        return upstream(new Request(url,opts));
    }});
    await assert.rejects(verify('Bearer '+credential),{status:401});
    const member = await verify('Bearer '+grant.token);
    const scope = crypto.randomUUID()+':delegate:'+crypto.randomUUID();
    assert.equal((await send('admin-proof',grant.token,audience,scope)).status,401);
    const proof = (await (await send('admin-proof',credential,audience,scope)).json()).proof;
    assert.match(proof,/^fap1\./);
    assert.equal((await send('verify',proof)).status,401);
    await assert.rejects(verify('Bearer '+proof,scope.replace('delegate','offer')),{status:401});
    assert.equal(await verify('Bearer '+proof,scope),member);
    await assert.rejects(verify('Bearer '+proof,scope),{status:401});
    const second = await (await send('session',credential)).json();
    assert.equal(await verify('Bearer '+second.token),member);
    await db.prepare('UPDATE friend_album_grants SET expires_at=0 WHERE hash=?').bind(await digest(second.token)).run();
    await assert.rejects(verify('Bearer '+second.token),{status:401});
    await db.prepare('UPDATE album_accounts SET enabled=0').run();
    await assert.rejects(verify('Bearer '+grant.token),{status:401});
});
