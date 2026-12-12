-- Apply only to the official D1, before enabling statistics-capable Workers.
CREATE TABLE IF NOT EXISTS official_activity (
    member TEXT PRIMARY KEY,
    last_seen INTEGER NOT NULL
);
CREATE INDEX IF NOT EXISTS official_activity_time ON official_activity(last_seen);
CREATE TABLE IF NOT EXISTS official_activity_sources (
    source TEXT PRIMARY KEY,
    first_seen INTEGER NOT NULL
);
CREATE TABLE IF NOT EXISTS official_storage_job (
    id INTEGER PRIMARY KEY CHECK(id=1),
    generation INTEGER NOT NULL DEFAULT 0,
    published INTEGER,
    published_started INTEGER,
    published_finished INTEGER,
    phase TEXT NOT NULL DEFAULT 'idle',
    cursor TEXT NOT NULL DEFAULT '',
    started INTEGER,
    lease TEXT,
    lease_until INTEGER NOT NULL DEFAULT 0,
    failed INTEGER
);
INSERT OR IGNORE INTO official_storage_job(id) VALUES(1);
CREATE TABLE IF NOT EXISTS official_storage_albums (
    generation INTEGER NOT NULL,
    album TEXT NOT NULL,
    title TEXT NOT NULL,
    state TEXT NOT NULL,
    PRIMARY KEY(generation,album)
);
CREATE TABLE IF NOT EXISTS official_storage_objects (
    generation INTEGER NOT NULL,
    key TEXT NOT NULL,
    album TEXT NOT NULL,
    category TEXT NOT NULL,
    bytes INTEGER NOT NULL,
    PRIMARY KEY(generation,key)
);
CREATE INDEX IF NOT EXISTS official_storage_ready_media ON friend_album_media(album_id,id) WHERE state='ready';
CREATE TABLE IF NOT EXISTS official_storage_expected (
    generation INTEGER NOT NULL,
    key TEXT NOT NULL,
    album TEXT NOT NULL,
    item TEXT NOT NULL,
    component TEXT NOT NULL,
    bytes INTEGER NOT NULL,
    PRIMARY KEY(generation,key)
);
CREATE TABLE IF NOT EXISTS official_storage_totals (
    generation INTEGER NOT NULL,
    album TEXT NOT NULL,
    category TEXT NOT NULL,
    objects INTEGER NOT NULL,
    bytes INTEGER NOT NULL,
    PRIMARY KEY(generation,album,category)
);
CREATE TABLE IF NOT EXISTS official_storage_checks (
    generation INTEGER NOT NULL,
    album TEXT NOT NULL,
    category TEXT NOT NULL,
    objects INTEGER NOT NULL,
    bytes INTEGER NOT NULL,
    PRIMARY KEY(generation,album,category)
);
