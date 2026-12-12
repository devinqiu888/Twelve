import { DatabaseSync } from 'node:sqlite';
import { join } from 'node:path';
import { provisionPassword } from './connection-gate.mjs';
if(process.argv[2]!=='rotate')throw new Error('Use connection-password.mjs rotate to issue a new connection password and revoke previous grants.');
const db=new DatabaseSync(join(process.env.DATA_DIR||'./data','albums.sqlite'),{timeout:5000});
try {process.stdout.write(provisionPassword(db)+'\n');} finally {db.close();}
