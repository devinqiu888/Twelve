
export const activityWindow = 7 * 86400000;

export function observeActivity(c, source, member) {
    if (!c.env.observeSiteMember) return;
    const now = Date.now();
    const db = c.env.CLOUDSTORAGE_DB;
    c.executionCtx.waitUntil((async () => {
        try {
            await db.batch([
                db.prepare(`INSERT INTO official_activity(member,last_seen) VALUES(?,?)
                    ON CONFLICT(member) DO UPDATE SET last_seen=MAX(last_seen,excluded.last_seen)`).bind(member, now),
                db.prepare('INSERT OR IGNORE INTO official_activity_sources VALUES(?,?)').bind(source, now),
            ]);
        } catch {
            console.warn(JSON.stringify({ event: 'official_activity_write_failed', source }));
        }
    })());
}
