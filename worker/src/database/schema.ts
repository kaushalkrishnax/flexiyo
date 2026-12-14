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
    recoveryEmail: text('recovery_email'),
    accountName: text('account_name'),
    dob: text('dob'),
    primaryEmailVerified: integer('primary_email_verified').notNull().default(0),
    recoveryEmailVerified: integer('recovery_email_verified').notNull().default(0),
    passwordResetTokenHash: text('password_reset_token_hash'),
    passwordResetExpiresAt: integer('password_reset_expires_at'),
    dataResetScheduledAt: integer('data_reset_scheduled_at'),
    deletionScheduledAt: integer('deletion_scheduled_at'),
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
    bioWork: text('bio_work'),
    bioText: text('bio_text'),
    bioLinks: text('bio_links'),
    avatarUrl: text('avatar_url'),
    bannerUrl: text('banner_url'),
    postsCount: integer('posts_count').notNull().default(0),
    followersCount: integer('followers_count').notNull().default(0),
    followingCount: integer('following_count').notNull().default(0),
    basedIn: text('based_in'),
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
