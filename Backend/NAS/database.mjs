import { DatabaseSync } from 'node:sqlite';
import { randomBytes } from 'node:crypto';
import { readFileSync } from 'node:fs';
import { join } from 'node:path';

import { migrateAlbumWrites } from './album-writes.mjs';

const schema = new URL('../Cloud/schema.sql', import.meta.url);

// The shared album service uses only this subset of the D1 prepared statement API.
class Query {
    constructor(statement, values = []) {
        this.statement = statement;
        this.values = values;
    }
    bind(...values) { return new Query(this.statement, values); }
    first() { return this.statement.get(...this.values) ?? null; }
    all() { return { results: this.statement.all(...this.values) }; }
    run() { return { meta: this.statement.run(...this.values) }; }
}

export function openAlbumDatabase(folder) {
    // Hold an OS-released SQLite writer lock for the lifetime of this single disk writer.
    const writer = new DatabaseSync(join(folder, 'writer.sqlite'));
    let database;
    try {
        writer.exec('BEGIN IMMEDIATE');
        database = new DatabaseSync(join(folder, 'albums.sqlite'));
        database.exec('PRAGMA journal_mode=WAL; PRAGMA synchronous=FULL; PRAGMA foreign_keys=ON');
        const existingInstance=!!database.prepare("SELECT 1 FROM sqlite_master WHERE type='table' AND name='friend_album_instance'").get();
        database.exec('BEGIN IMMEDIATE');
        if (database.prepare("SELECT 1 FROM sqlite_master WHERE type='table' AND name='friend_album_roles'").get())
            database.exec(readFileSync(new URL('../Cloud/merge-album-settings.sql',import.meta.url),'utf8'));
        database.exec(readFileSync(schema, 'utf8'));
        database.exec('CREATE TABLE IF NOT EXISTS nas_settings (name TEXT PRIMARY KEY, value TEXT NOT NULL)');
        database.prepare("INSERT OR IGNORE INTO nas_settings VALUES ('transfer-key',?)").run(randomBytes(32).toString('hex'));
        database.prepare("INSERT OR IGNORE INTO nas_settings VALUES ('connection-admission',?)").run(existingInstance?'null':'{}');
        migrateAlbumWrites(database);
        database.exec('COMMIT');
        return {
            sqlite: database,
            transferKey: database.prepare("SELECT value FROM nas_settings WHERE name='transfer-key'").get().value,
            prepare: sql => new Query(database.prepare(sql)),
            batch(queries) {
                database.exec('BEGIN IMMEDIATE');
                try {
                    // SELECT results are needed for join(); writes return D1's changes metadata.
                    const results = queries.map(query => query.statement.columns().length ? query.all() : query.run());
                    database.exec('COMMIT');
                    return results;
                } catch (error) {
                    database.exec('ROLLBACK');
                    throw error;
                }
            },
            close() { database.close(); writer.close(); }
        };
    } catch (error) {
        database?.close();
        writer.close();
        throw error;
    }
}
