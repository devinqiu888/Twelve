import { mkdirSync, readFileSync } from 'node:fs';
import { join } from 'node:path';
import { DatabaseSync } from 'node:sqlite';

// Adapt the prepared statements used by the shared account and grant handlers to local SQLite.
export function openAuthDatabase(directory) {
    mkdirSync(directory, { recursive: true, mode: 0o700 });
    const sql = new DatabaseSync(join(directory, 'auth.sqlite'));
    try {
        sql.exec('PRAGMA busy_timeout=5000; PRAGMA journal_mode=WAL; PRAGMA synchronous=FULL');
        sql.exec(readFileSync(new URL('../shared/schema.sql', import.meta.url), 'utf8'));
    } catch (error) {
        sql.close();
        throw error;
    }
    return {
        prepare(text) {
            const statement = sql.prepare(text);
            return {
                bind(...args) {
                    return {
                        first: () => statement.get(...args) ?? null,
                        run: () => statement.run(...args),
                    };
                },
            };
        },
        batch(writes) {
            sql.exec('BEGIN IMMEDIATE');
            try {
                const results = writes.map(write => write.run());
                sql.exec('COMMIT');
                return results;
            } catch (error) {
                sql.exec('ROLLBACK');
                throw error;
            }
        },
        close: () => sql.close(),
    };
}
