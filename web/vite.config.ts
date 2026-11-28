import { sveltekit } from "@sveltejs/kit/vite";
import { defineConfig } from "vitest/config";

export default defineConfig({
  plugins: [sveltekit()],
  // Das Sechseckraster teilt die Web-App mit dem Anlege-Job und den Edge Functions.
  server: { fs: { allow: ["../supabase/functions/_shared"] } },
  test: { include: ["src/**/*.test.ts"] },
});
