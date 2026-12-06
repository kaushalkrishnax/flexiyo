ALTER TABLE users ADD COLUMN notif_receive TEXT NOT NULL DEFAULT 'everyone' CHECK (notif_receive IN ('everyone', 'followers', 'disabled'));
ALTER TABLE users ADD COLUMN notif_show_content TEXT NOT NULL DEFAULT 'everyone' CHECK (notif_show_content IN ('everyone', 'followers', 'disabled'));
