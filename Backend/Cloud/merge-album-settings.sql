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
INSERT INTO friend_album_settings(album_id,mode,limit_mib,quota_mib,photo_mib,video_mib,live_mib,album_limit,member_limit,expires)
SELECT a.id,COALESCE(x.mode,'approval'),COALESCE(c.limit_mib,5120),l.quota_mib,
       COALESCE(l.photo_mib,100),COALESCE(l.video_mib,1024),COALESCE(l.live_mib,1124),
       COALESCE(d.album_limit,4),COALESCE(d.member_limit,2),COALESCE(e.expires,0)
FROM friend_albums a LEFT JOIN friend_album_access x ON x.album_id=a.id
LEFT JOIN friend_album_capacity c ON c.album_id=a.id LEFT JOIN friend_album_limits l ON l.album_id=a.id
LEFT JOIN friend_album_download_settings d ON d.album_id=a.id LEFT JOIN friend_album_invite_expiry e ON e.album_id=a.id;
ALTER TABLE friend_album_members ADD COLUMN access TEXT NOT NULL DEFAULT 'contribute' CHECK(access IN ('view','download','contribute'));
ALTER TABLE friend_album_members ADD COLUMN assistant INTEGER NOT NULL DEFAULT 0 CHECK(assistant IN (0,1));
UPDATE friend_album_members AS m SET access=r.access,assistant=r.assistant
FROM friend_album_roles AS r WHERE r.album_id=m.album_id AND r.member=m.member;
DROP TABLE friend_album_download_settings;
DROP TABLE friend_album_access;
DROP TABLE friend_album_capacity;
DROP TABLE friend_album_limits;
DROP TABLE friend_album_invite_expiry;
DROP TABLE friend_album_roles;
