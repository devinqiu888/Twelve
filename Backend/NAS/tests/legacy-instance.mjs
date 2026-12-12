import { DatabaseSync } from 'node:sqlite';
import { readFileSync } from 'node:fs';
import { join } from 'node:path';
// A real pre-admission database, not a switch in the production request handler.
export function legacyInstance(folder){
    const db=new DatabaseSync(join(folder,'albums.sqlite'));
    try{db.exec(readFileSync(new URL('../../Cloud/schema.sql',import.meta.url),'utf8'));}finally{db.close();}
}
