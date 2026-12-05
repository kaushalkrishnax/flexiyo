import { index, integer, sqliteTable, text } from 'drizzle-orm/sqlite-core';

// Drizzle is used only by the auth and user-search routes. All other Worker
// routes use D1 prepared statements against worker/migrations/*.sql.
export const users = sqliteTable(
  'users',
  {
    id: text('id').primaryKey(),
    passwordHash: text('password_hash').notNull(),
    email: text('email'),
    googleId: text('google_id'),
    emailVerified: integer('email_verified').notNull().default(0),
    createdAt: integer('created_at').notNull().default(0),
  },
  (table) => ({
    emailIdx: index('idx_users_email').on(table.email),
    googleIdIdx: index('idx_users_google_id').on(table.googleId),
  }),
);

export const userProfiles = sqliteTable(
  'user_profiles',
  {
    id: text('id').primaryKey(),
    userId: text('user_id').notNull().references(() => users.id, { onDelete: 'cascade' }),
    username: text('username').notNull(),
    name: text('name'),
    pronouns: text('pronouns'),
    designation: text('designation'),
    bioText: text('bio_text'),
    bioLinks: text('bio_links'),
    avatarUrl: text('avatar_url'),
    bannerUrl: text('banner_url'),
    postsCount: integer('posts_count').notNull().default(0),
    followersCount: integer('followers_count').notNull().default(0),
    followingCount: integer('following_count').notNull().default(0),
    originCountry: text('origin_country'),
    profileNumber: integer('profile_number').notNull(),
    createdAt: integer('created_at').notNull().default(0),
    updatedAt: integer('updated_at').notNull().default(0),
  },
  (table) => ({
    userIdIdx: index('idx_user_profiles_user_id').on(table.userId, table.profileNumber),
  }),
);

export const tokenRevocations = sqliteTable(
  'token_revocations',
  {
    jti: text('jti').primaryKey(),
    userId: text('user_id').notNull().references(() => users.id, { onDelete: 'cascade' }),
    expiresAt: integer('expires_at').notNull(),
  },
  (table) => ({
    expiresIdx: index('idx_token_revocations_expires').on(table.expiresAt),
    userIdx: index('idx_token_revocations_user').on(table.userId),
  }),
);
