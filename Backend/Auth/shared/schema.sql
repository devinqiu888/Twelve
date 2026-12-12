CREATE TABLE IF NOT EXISTS friend_album_grants (
    hash TEXT PRIMARY KEY,
    user_id TEXT NOT NULL,
    audience TEXT NOT NULL,
    expires_at INTEGER NOT NULL
);
CREATE INDEX IF NOT EXISTS idx_friend_album_grants_expiry ON friend_album_grants(expires_at);

CREATE TABLE IF NOT EXISTS album_accounts (
    id TEXT PRIMARY KEY,
    key_hash TEXT UNIQUE NOT NULL,
    enabled INTEGER NOT NULL DEFAULT 1
);
