import { bindings, defineConfig } from "cf/config";

export default defineConfig({
	worker: {
		name: "flexiyo-gdd",
		compatibilityDate: "2026-09-17",
		entrypoint: "src/index.ts",
		env: {
			GDD_BUCKET: bindings.r2({
				name: "flexiyo-media",
			}),
		},
	},
});
