PRAGMA foreign_keys = OFF;

ALTER TABLE conversations RENAME TO chats;
ALTER TABLE conversation_key_epochs RENAME TO chat_key_epochs;
ALTER TABLE conversation_user_state RENAME TO chat_user_state;

ALTER TABLE messages RENAME COLUMN conversation_id TO chat_id;
ALTER TABLE message_reactions RENAME COLUMN conversation_id TO chat_id;
ALTER TABLE media RENAME COLUMN conversation_id TO chat_id;
ALTER TABLE chat_key_epochs RENAME COLUMN conversation_id TO chat_id;
ALTER TABLE device_key_envelopes RENAME COLUMN conversation_id TO chat_id;
ALTER TABLE chat_user_state RENAME COLUMN conversation_id TO chat_id;

PRAGMA foreign_keys = ON;
