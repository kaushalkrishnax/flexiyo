import { bindings, defineConfig, exports, triggers } from "cf/config";

// Secret-like files were detected but not read or migrated: .dev.vars. Only `secrets.required` entries are migrated.
// https://developers.cloudflare.com/workers/configuration/secrets/

export default defineConfig(({ mode }) => {
	const isDev = mode === "dev";
	const workerName = isDev ? "flexiyo-dev" : "flexiyo";
	const webOrigin = isDev
		? "https://main.flexiyo.pages.dev"
		: "https://flexiyo.kkrx.dev";
	const apiDomain = isDev
		? "api-dev.flexiyo.kkrx.dev"
		: "api.flexiyo.kkrx.dev";
	const mediaBucketName = isDev ? "flexiyo-media-dev" : "flexiyo-media";
	const exportBucketName = isDev ? "flexiyo-exports-dev" : "flexiyo-exports";

	return {
		worker: {
			name: workerName,
			domains: [apiDomain],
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
				ALLOWED_ORIGINS: bindings.text(webOrigin),
				GOOGLE_OAUTH_CLIENT_ID: bindings.text("1053892601915-pv8md97j50fb70u72rrdkfkvlfabog25.apps.googleusercontent.com"),
				MEDIA_DAILY_DOWNLOAD_BYTES: bindings.text("209715200"),
				MEDIA_DAILY_UPLOAD_BYTES: bindings.text("52428800"),
				MEDIA_MAX_UPLOAD_BYTES: bindings.text("26214400"),
				MEDIA_TTL_DAYS: bindings.text("15"),
				...(isDev
					? {
							TURSO_DB_URL: bindings.secret(),
						}
					: {
							TURSO_DB_URL: bindings.text("libsql://flexiyo-db-kaushalkrishnax.aws-ap-south-1.turso.io"),
						}),
				USER_WORKERS_AI_PER_DAY_LIMIT: bindings.text("100"),
				EXPORT_BUCKET_NAME: bindings.text(exportBucketName),
				EXPORT_GATE_BASE_URL: bindings.text(webOrigin),
				APP_BASE_URL: bindings.text(webOrigin),
				MAX_GROUP_MEMBERS: bindings.text("250"),
				RESET_DELETE_MONTHLY_READ_LIMIT: bindings.text("50000000"),
				RESET_DELETE_MONTHLY_WRITE_LIMIT: bindings.text("2000000"),
				RESET_DELETE_BATCH_SIZE: bindings.text("200"),
				MEDIA: bindings.r2({
					name: mediaBucketName,
				}),
				EXPORT_BUCKET: bindings.r2({
					name: exportBucketName,
				}),
				CHAT_ROOM: bindings.durableObject({
					worker: workerName,
					exportName: "ChatRoom",
				}),
				GROUP_ROOM: bindings.durableObject({
					worker: workerName,
					exportName: "GroupRoom",
				}),
				CALL_ROOM: bindings.durableObject({
					worker: workerName,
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
	};
});
