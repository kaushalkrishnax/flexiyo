import { bindings, defineConfig, exports, triggers } from "cf/config";

/**
 * Secret-like files were detected but not read or migrated: .dev.vars. Only `secrets.required` entries are migrated.
 * @see https://developers.cloudflare.com/workers/configuration/secrets/
 */

export default defineConfig({
	worker: {
		name: "flexiyo",
		compatibilityDate: "2025-09-06",
		compatibilityFlags: [
			"nodejs_compat",
		],
		entrypoint: "src/index.ts",
		placement: {
			mode: "smart",
		},
		cache: {
			enabled: true,
		},
		observability: {
			logs: {
				enabled: true,
				headSamplingRate: 0.1,
				invocationLogs: true,
				persist: false,
			},
			traces: {
				enabled: true,
				headSamplingRate: 0.1,
				persist: true,
			},
		},
		triggers: [
			triggers.scheduled({
				schedule: "0 * * * *",
			}),
		],
		env: {
			BREVO_SENDER_EMAIL: bindings.text("noreply@flexiyo.kkrx.dev"),
			BREVO_SENDER_NAME: bindings.text("Flexiyo"),
			CORS_ORIGIN: bindings.text("https://flexiyo.kkrx.dev"),
			GOOGLE_OAUTH_CLIENT_ID: bindings.text("1053892601915-pv8md97j50fb70u72rrdkfkvlfabog25.apps.googleusercontent.com"),
			MEDIA_DAILY_DOWNLOAD_BYTES: bindings.text("209715200"),
			MEDIA_DAILY_UPLOAD_BYTES: bindings.text("52428800"),
			MEDIA_MAX_UPLOAD_BYTES: bindings.text("26214400"),
			MEDIA_TTL_DAYS: bindings.text("14"),
			TURSO_DB_URL: bindings.text("libsql://flexiyo-db-kaushalkrishnax.aws-ap-south-1.turso.io"),
			USER_WORKERS_AI_PER_DAY_LIMIT: bindings.text("100"),
			EXPORT_BUCKET_NAME: bindings.text("flexiyo-exports"),
			EXPORT_GATE_BASE_URL: bindings.text("https://flexiyo.kkrx.dev"),
			APP_BASE_URL: bindings.text("https://flexiyo.kkrx.dev"),
			MAX_GROUP_MEMBERS: bindings.text("250"),
			RESET_DELETE_MONTHLY_READ_LIMIT: bindings.text("50000000"),
			RESET_DELETE_MONTHLY_WRITE_LIMIT: bindings.text("2000000"),
			RESET_DELETE_BATCH_SIZE: bindings.text("200"),
			MEDIA: bindings.r2({
				name: "flexiyo-media",
			}),
			EXPORT_BUCKET: bindings.r2({
				name: "flexiyo-exports",
			}),
			CHAT_ROOM: bindings.durableObject({
				/**
				 * cf migrate: `CHAT_ROOM` binds to `ChatRoom`, which this Worker exports. Use `exports.ChatRoom` from `cloudflare:workers` (or `ctx.exports.ChatRoom`) instead: it's typed, and in a Preview it stays inside the Preview. Then remove `CHAT_ROOM` from `worker.env`. `exports` needs a `compatibilityDate` of `2025-11-17` or later, or the `enable_ctx_exports` compatibility flag.
				 * @see https://developers.cloudflare.com/workers/runtime-apis/context/#exports
				 */
				worker: "flexiyo",
				exportName: "ChatRoom",
			}),
			GROUP_ROOM: bindings.durableObject({
				worker: "flexiyo",
				exportName: "GroupRoom",
			}),
			CALL_ROOM: bindings.durableObject({
				worker: "flexiyo",
				exportName: "CallRoom",
			}),
			AI: bindings.ai({}),
		},
		exports: {
			ChatRoom: exports.durableObject({
				storage: "sqlite",
			}),
			GroupRoom: exports.durableObject({
				storage: "sqlite",
			}),
			CallRoom: exports.durableObject({
				storage: "sqlite",
			}),
		},
	},
});
