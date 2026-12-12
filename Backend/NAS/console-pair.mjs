import { DatabaseSync } from 'node:sqlite';
import { randomBytes,createHash,randomUUID } from 'node:crypto';
import { join } from 'node:path';
import { transaction } from './operations.mjs';
const db=new DatabaseSync(join(process.env.DATA_DIR||'./data','albums.sqlite'),{timeout:5000});
const action=process.argv[2];
try {
    transaction(db,()=>{
        if(action==='revoke'){
            db.exec("DELETE FROM nas_passkey; DELETE FROM nas_settings WHERE name='console-bootstrap'");
        } else if(action==='pair'){
            if(db.prepare('SELECT 1 FROM nas_passkey').get())throw new Error('已有管理员；重置须先显式 revoke');
            const code=randomBytes(32).toString('base64url');
            const hash=createHash('sha256').update(code).digest('hex');
            db.prepare("INSERT OR REPLACE INTO nas_settings VALUES('console-bootstrap',?)").run(JSON.stringify({hash,until:Date.now()+600000}));
            process.stdout.write(code+'\n');
        } else throw new Error('Use: console-pair.mjs pair | revoke');
        db.prepare("INSERT INTO nas_audit(at,actor,action,request) VALUES(?,'local-terminal',?,?)").run(Date.now(),action,randomUUID());
    });
} finally {db.close();}
