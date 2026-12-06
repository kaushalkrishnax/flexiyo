PRAGMA foreign_keys = ON;

ALTER TABLE user_profiles RENAME COLUMN designation TO bio_work;
ALTER TABLE user_profiles RENAME COLUMN origin_country TO based_in;
