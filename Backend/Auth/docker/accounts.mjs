import { digest, randomKey } from '../shared/grants.mjs';
import { openAuthDatabase } from './database.mjs';

const [action, id, ...extra] = process.argv.slice(2);
if (extra.length || !(action === 'create' ? !id : ['rotate', 'disable'].includes(action) && id)) {
    console.error('Usage: node docker/accounts.mjs create | rotate <account-id> | disable <account-id>');
    process.exit(1);
}
process.umask(0o077);
const db = openAuthDatabase(process.env.DATA_DIR || './data');
try {
    if (action === 'create') {
        const account = crypto.randomUUID();
        const key = randomKey('fac_');
        db.prepare('INSERT INTO album_accounts(id,key_hash) VALUES (?,?)').bind(account, await digest(key)).run();
        console.log('账号 ID:', account);
        console.log('个人登录码:', key);
    } else {
        const key = action === 'rotate' ? randomKey('fac_') : null;
        const change = key
            ? db.prepare('UPDATE album_accounts SET key_hash=? WHERE id=? AND enabled=1').bind(await digest(key), id)
            : db.prepare('UPDATE album_accounts SET enabled=0 WHERE id=?').bind(id);
        const [result] = db.batch([change, db.prepare('DELETE FROM friend_album_grants WHERE user_id=?').bind(id)]);
        if (!result.changes) throw new Error('找不到可执行该操作的账号');
        console.log(key ? '新的个人登录码: ' + key : '账号已停用');
    }
} catch (error) {
    console.error(error.message);
    process.exitCode = 1;
} finally {
    db.close();
}
