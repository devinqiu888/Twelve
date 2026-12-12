ALTER TABLE site_invites ADD COLUMN max_uses INTEGER NOT NULL DEFAULT 1 CHECK(max_uses BETWEEN 1 AND 1000);
CREATE TABLE IF NOT EXISTS site_connection_grants (
    token_hash TEXT PRIMARY KEY, invite_id TEXT NOT NULL REFERENCES site_invites(id), expires INTEGER NOT NULL
);
CREATE INDEX IF NOT EXISTS site_grants_invite ON site_connection_grants(invite_id);
INSERT INTO site_connection_grants SELECT grant,id,grant_expires FROM site_invites WHERE grant IS NOT NULL;
