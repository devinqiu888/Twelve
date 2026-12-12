import { digest, randomKey } from '../shared/grants.mjs';

const key = randomKey('fac_');
const id = crypto.randomUUID();
console.log('账号 ID:', id);
console.log('个人登录码（请私下交给该用户）:', key);
console.log('在认证实例的 D1 数据库执行以下 SQL 以启用这个账号：');
console.log(`INSERT INTO album_accounts(id,key_hash) VALUES ('${id}','${await digest(key)}');`);
