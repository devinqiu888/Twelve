import assert from 'node:assert/strict';
import { spawn } from 'node:child_process';
import { once } from 'node:events';
import { mkdtemp, rm } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { createInterface } from 'node:readline';
import test from 'node:test';
import { fileURLToPath } from 'node:url';

test('standalone NAS without HOST binds an ephemeral loopback port', { timeout: 15000 }, async t => {
    const folder = await mkdtemp(join(tmpdir(), 'twelve-bind-'));
    const child = spawn(process.execPath, [fileURLToPath(new URL('../server.mjs', import.meta.url))], {
        env: { DATA_DIR: folder, PUBLIC_ORIGIN: 'https://nas.example', PORT: '0', AUTH_MODE: 'device' },
        stdio: ['ignore', 'pipe', 'inherit'],
    });
    const closed = once(child, 'close');
    t.after(async () => {
        child.kill();
        await closed;
        await rm(folder, { recursive: true, force: true });
    });
    for await (const line of createInterface({ input: child.stdout })) {
        const match = /^Twelve NAS listening: 127\.0\.0\.1 (\d+)$/.exec(line);
        assert.ok(match, 'expected the OS-reported IPv4 loopback listener');
        const response = await fetch('http://127.0.0.1:' + match[1] + '/friend-albums/server-info');
        assert.equal((await response.json()).service, 'friend-album');
        return;
    }
    assert.fail('server exited before reporting its listener');
});
