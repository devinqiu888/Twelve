import assert from 'node:assert/strict';
import { createHmac } from 'node:crypto';
import test from 'node:test';
import { readTransferClaims, signTransferSession } from '../Backend/Cloud/transferSession.js';
import { transferTokenMiddleware } from '../Backend/Cloud/Transfer/transferToken.js';

const env = { CLOUDSTORAGE_TRANSFER_SECRET: 'synthetic-transfer-contract' };
const scope = { sub: 'test-member', grantID: 'owner', album: 'test-album', item_id: 'test-item' };

test('existing v1 tickets retain their wire format and verified component scope', async () => {
    for (const component of [undefined, 'original', 'paired', 'thumbnail']) {
        const claims = { ...scope, action: component ? 'friend-download' : 'friend-upload', component };
        const {session_key} = await signTransferSession(env, claims, 1800);
        const [body, signature] = session_key.split('.');
        const expected = createHmac('sha256', env.CLOUDSTORAGE_TRANSFER_SECRET).update(body).digest('base64url');
        assert.equal(signature, expected);
        const verified = await readTransferClaims('Bearer ' + session_key, env);
        assert.equal(verified.exp - verified.iat, 1800);
        assert.equal(verified.component, component);
        assert.equal(verified.grantID, scope.grantID);
    }
});

test('verification requires a current ticket from the deployment and uses only Authorization', async () => {
    const expired = await signTransferSession(env, { ...scope, action: 'friend-upload' }, -1);
    await assert.rejects(readTransferClaims('Bearer ' + expired.session_key, env), {status: 401});
    const local = await signTransferSession(env, { ...scope, action: 'friend-upload' });
    await assert.rejects(readTransferClaims('Bearer ' + local.session_key, {CLOUDSTORAGE_TRANSFER_SECRET:'other-test-deployment'}), {status:401});
    await assert.rejects(transferTokenMiddleware({
        env,
        header() {},
        req: { header(name) { assert.equal(name, 'Authorization'); } }
    }, () => assert.fail('unexpected authenticated request')), {status: 401});
});
