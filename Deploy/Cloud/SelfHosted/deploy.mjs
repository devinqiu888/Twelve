import { execFileSync } from 'node:child_process';
import { mkdtempSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join, resolve } from 'node:path';
import { experimental_readRawConfig } from 'wrangler';

// Workers Builds fills in the account-specific binding IDs in the template.
const { rawConfig: config } = experimental_readRawConfig({ config: 'wrangler.jsonc' });
const verify = process.argv.includes('--dry-run');
const zone = verify ? 'twelve.invalid' : config.vars.ALBUM_ZONE.trim().toLowerCase();
const label = '[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?';
if (zone.length > 246 || !new RegExp('^' + label + '(?:\\.' + label + ')+$').test(zone) ||
    ['example.com', 'example.org', 'example.net'].includes(zone)) {
    throw new Error('请在 ALBUM_ZONE 填写 Cloudflare 账户中已激活的域名。');
}
const api = 'https://albums.' + zone;
Object.assign(config.vars, {
    ADMIN_ORIGIN: 'https://admin.' + zone,
    FRIEND_ALBUM_PUBLIC_ORIGIN: api,
    FRIEND_ALBUM_TRANSFER_BASE_URL: 'https://files.' + zone + '/friend-albums',
    FRIEND_ALBUM_INVITATION_BASE_URL: api + '/a',
});
config.routes = ['albums', 'files', 'admin'].map(prefix => ({
    pattern: prefix + '.' + zone, custom_domain: true,
}));
config.main = resolve(config.main);
const staging = mkdtempSync(join(tmpdir(), 'twelve-deploy-'));
try {
    const path = join(staging, 'wrangler.json');
    writeFileSync(path, JSON.stringify(config));
    const run = (...args) => execFileSync(process.execPath,
        [resolve('node_modules/wrangler/bin/wrangler.js'), ...args, '--config', path], { stdio: 'inherit' });
    for (const file of ['Backend/Cloud/schema.sql', 'Backend/Cloud/Statistics/schema.sql',
        'Deploy/Cloud/SelfHosted/console.sql']) {
        const target = verify ? ['--local', '--persist-to', staging] : ['--remote'];
        run('d1', 'execute', 'CLOUDSTORAGE_DB', ...target, '--yes', '--file', resolve(file));
    }
    run('deploy', ...(verify ? ['--dry-run'] : []));
} finally {
    rmSync(staging, { recursive: true, force: true });
}
