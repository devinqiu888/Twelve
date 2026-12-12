CREATE TABLE IF NOT EXISTS friend_album_download_streams (
    lease TEXT PRIMARY KEY, album_id TEXT NOT NULL, member TEXT NOT NULL, item TEXT NOT NULL,
    component TEXT NOT NULL, expires INTEGER NOT NULL,
    UNIQUE(album_id,member,item,component)
);
CREATE INDEX IF NOT EXISTS friend_album_download_expiry ON friend_album_download_streams(expires);

CREATE TABLE IF NOT EXISTS friend_albums (
    id TEXT PRIMARY KEY,
    owner TEXT NOT NULL,
    title TEXT NOT NULL,
    invitation TEXT NOT NULL UNIQUE,
    created INTEGER NOT NULL
);
CREATE TABLE IF NOT EXISTS friend_album_members (
    album_id TEXT NOT NULL REFERENCES friend_albums(id),
    member TEXT NOT NULL,
    access TEXT NOT NULL DEFAULT 'contribute' CHECK(access IN ('view','download','contribute')),
    assistant INTEGER NOT NULL DEFAULT 0 CHECK(assistant IN (0,1)),
    PRIMARY KEY (album_id, member)
);
CREATE INDEX IF NOT EXISTS friend_album_members_device ON friend_album_members(member);
CREATE TABLE IF NOT EXISTS friend_album_media (
    album_id TEXT NOT NULL REFERENCES friend_albums(id),
    id TEXT NOT NULL,
    author TEXT NOT NULL,
    kind TEXT NOT NULL,
    manifest TEXT NOT NULL,
    bytes INTEGER NOT NULL,
    state TEXT NOT NULL DEFAULT 'pending',
    created INTEGER NOT NULL,
    PRIMARY KEY (album_id, id)
);
CREATE INDEX IF NOT EXISTS friend_album_media_list ON friend_album_media(album_id, state, id);
CREATE INDEX IF NOT EXISTS friend_album_media_cleanup ON friend_album_media(state, created);
CREATE TABLE IF NOT EXISTS friend_album_transfers (
    album_id TEXT NOT NULL, item TEXT NOT NULL, component TEXT NOT NULL, upload_id TEXT NOT NULL,
    PRIMARY KEY (album_id, item, component)
);
CREATE TABLE IF NOT EXISTS friend_album_parts (
    album_id TEXT NOT NULL, item TEXT NOT NULL, component TEXT NOT NULL, number INTEGER NOT NULL, etag TEXT NOT NULL,
    PRIMARY KEY (album_id, item, component, number)
);

CREATE TABLE IF NOT EXISTS friend_album_applications (
    id TEXT PRIMARY KEY,
    album_id TEXT NOT NULL REFERENCES friend_albums(id),
    member TEXT NOT NULL,
    invitation TEXT NOT NULL,
    name TEXT NOT NULL,
    note TEXT NOT NULL,
    status TEXT NOT NULL CHECK(status IN ('pending','approved','denied','removed')),
    created INTEGER NOT NULL,
    UNIQUE(album_id, member)
);
CREATE INDEX IF NOT EXISTS friend_album_applications_member ON friend_album_applications(member, status);
INSERT OR IGNORE INTO friend_album_applications(id,album_id,member,invitation,name,note,status,created)
SELECT lower(hex(randomblob(16))),a.id,m.member,a.invitation,'成员','', 'approved',a.created
FROM friend_album_members m JOIN friend_albums a ON a.id=m.album_id WHERE m.member<>a.owner;

CREATE TABLE IF NOT EXISTS friend_album_instance (
    id INTEGER PRIMARY KEY CHECK (id=1),
    admin_member TEXT,
    pairing_hash TEXT,
    pairing_until INTEGER,
    name TEXT,
    create_policy TEXT NOT NULL DEFAULT 'members' CHECK (create_policy IN ('members','admin')),
    default_album_mib INTEGER NOT NULL DEFAULT 5120
);
INSERT OR IGNORE INTO friend_album_instance(id) VALUES(1);
CREATE TABLE IF NOT EXISTS friend_album_settings (
    album_id TEXT PRIMARY KEY REFERENCES friend_albums(id),
    mode TEXT NOT NULL DEFAULT 'approval' CHECK(mode IN ('approval','link','paused')),
    limit_mib INTEGER NOT NULL DEFAULT 5120,
    quota_mib INTEGER CHECK(quota_mib > 0),
    photo_mib INTEGER NOT NULL DEFAULT 100 CHECK(photo_mib BETWEEN 1 AND 100),
    video_mib INTEGER NOT NULL DEFAULT 1024 CHECK(video_mib BETWEEN 1 AND 1024),
    live_mib INTEGER NOT NULL DEFAULT 1124 CHECK(live_mib BETWEEN 1 AND 1124),
    album_limit INTEGER NOT NULL DEFAULT 4,
    member_limit INTEGER NOT NULL DEFAULT 2,
    expires INTEGER NOT NULL DEFAULT 0
);
INSERT OR IGNORE INTO friend_album_settings(album_id) SELECT id FROM friend_albums;

CREATE TABLE IF NOT EXISTS friend_album_handoffs (
    album_id TEXT PRIMARY KEY REFERENCES friend_albums(id), sender TEXT NOT NULL, recipient TEXT NOT NULL,
    expires INTEGER NOT NULL, FOREIGN KEY(album_id,recipient) REFERENCES friend_album_members(album_id,member) ON DELETE CASCADE
);
CREATE TABLE IF NOT EXISTS friend_album_encryption (
    album_id TEXT PRIMARY KEY REFERENCES friend_albums(id),
    key_id TEXT NOT NULL CHECK(length(key_id)=64)
);
-- Never infer legacy status from a missing key ID. Capture only rows observed at activation.
CREATE TABLE IF NOT EXISTS friend_album_legacy_media (
    album_id TEXT NOT NULL,
    item TEXT NOT NULL,
    manifest TEXT NOT NULL,
    PRIMARY KEY (album_id,item),
    FOREIGN KEY (album_id,item) REFERENCES friend_album_media(album_id,id) ON DELETE CASCADE
);
CREATE TABLE IF NOT EXISTS friend_album_key_requests (
    album_id TEXT NOT NULL, member TEXT NOT NULL, public_key TEXT NOT NULL,
    expires INTEGER NOT NULL, envelope TEXT,
    PRIMARY KEY(album_id,member), UNIQUE(album_id,public_key),
    FOREIGN KEY(album_id,member) REFERENCES friend_album_members(album_id,member) ON DELETE CASCADE
);
CREATE TABLE IF NOT EXISTS friend_album_lifecycle (
    album_id TEXT PRIMARY KEY REFERENCES friend_albums(id),
    revision INTEGER NOT NULL DEFAULT 0,
    dissolved INTEGER NOT NULL DEFAULT 0 CHECK(dissolved IN (0,1))
);
CREATE TABLE IF NOT EXISTS friend_album_delete_receipts (
    key TEXT PRIMARY KEY,
    fingerprint TEXT NOT NULL,
    nonce TEXT NOT NULL,
    receipt TEXT NOT NULL,
    expires INTEGER NOT NULL
);
CREATE INDEX IF NOT EXISTS friend_album_delete_expiry ON friend_album_delete_receipts(expires);

CREATE TABLE IF NOT EXISTS friend_album_deleted_media (
    album_id TEXT NOT NULL REFERENCES friend_albums(id),
    item TEXT NOT NULL,
    PRIMARY KEY(album_id,item)
);
