import test from 'node:test';
import assert from 'node:assert/strict';
import { spawn, execFile } from 'node:child_process';
import { once } from 'node:events';
import { mkdtemp, rm } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { createInterface } from 'node:readline';
import { promisify } from 'node:util';

const run = promisify(execFile);
const cwd = new URL('../', import.meta.url);

test('persistent NAS login, audience isolation, account rotation and disabling', { timeout: 30000 }, async t => {
    const directory = await mkdtemp(join(tmpdir(), 'friend-album-auth-'));
    const env = { ...process.env, DATA_DIR: directory, HOST: '127.0.0.1', PORT: '0' };
    async function admin(...args) {
        return (await run(process.execPath, ['docker/accounts.mjs', ...args], { cwd, env })).stdout;
    }
    let child, exited, base;
    async function start() {
        child = spawn(process.execPath, ['docker/server.mjs'], { cwd, env, stdio: ['ignore', 'pipe', 'inherit'] });
        exited = once(child, 'exit');
        const lines = createInterface({ input: child.stdout });
        for await (const line of lines) {
            const match = /^Twelve Auth listening on port (\d+)$/.exec(line);
            if (match) { base = 'http://127.0.0.1:' + match[1]; return; }
        }
        throw new Error('Authentication service exited before listening');
    }
    async function stop() {
        if (child) { child.kill('SIGTERM'); await exited; child = undefined; }
    }
    t.after(async () => { await stop(); await rm(directory, { recursive: true, force: true }); });
    const audience = 'https://nas.example.com/friend-albums';
    const post = (path, token, target = audience) => fetch(base + '/api/auth/friend-album/' + path, {
        method: 'POST', headers: { Authorization: 'Bearer ' + token }, body: JSON.stringify({ audience: target }),
    });

    await start();
    assert.equal((await fetch(base + '/healthz')).status, 200);
    const account = await admin('create');
    const id = /账号 ID: ([\da-f-]+)/.exec(account)[1];
    const key = /fac_[a-f\d]{64}/.exec(account)[0];
    const session = await post('session', key);
    assert.equal(session.status, 200);
    const grant = await session.json();
    assert.equal((await post('verify', grant.token, 'https://other.example/friend-albums')).status, 401);
    await stop();
    await start();
    assert.deepEqual(await (await post('verify', grant.token)).json(), { member: grant.member });

    const replacement = /fac_[a-f\d]{64}/.exec(await admin('rotate', id))[0];
    assert.equal((await post('session', key)).status, 401);
    assert.equal((await post('verify', grant.token)).status, 401);
    const next = await (await post('session', replacement)).json();
    assert.equal(next.member, grant.member);
    await admin('disable', id);
    assert.equal((await post('verify', next.token)).status, 401);
    assert.equal((await post('session', replacement)).status, 401);
    const large = await fetch(base + '/api/auth/friend-album/session', { method: 'POST', body: 'x'.repeat(8192) });
    assert.equal(large.status, 413);
});
