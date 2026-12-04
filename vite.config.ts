import { defineConfig, loadEnv } from "vite";
import { tanstackStart } from "@tanstack/react-start/plugin/vite";
import viteReact from "@vitejs/plugin-react";
import tailwindcss from "@tailwindcss/vite";
import tsConfigPaths from "vite-tsconfig-paths";
import { nitro } from "nitro/vite";

export default defineConfig(({ mode }) => {
  const loaded = loadEnv(mode, process.cwd(), "");
  const nitroPlugin = process.env["VERCEL"] === "1" ? nitro({ preset: "vercel" }) : nitro();
  for (const key of [
    "APP_URL",
    "SUPABASE_URL",
    "SUPABASE_PUBLISHABLE_KEY",
    "SUPABASE_SERVICE_ROLE_KEY",
  ]) {
    if (!process.env[key] && loaded[key]) process.env[key] = loaded[key];
  }
  if (!process.env["APP_URL"] && mode === "development") {
    process.env["APP_URL"] = "http://localhost:3000";
  }

  return {
    server: {
      port: 3000,
    },
    plugins: [
      tsConfigPaths({
        projects: ["./tsconfig.json"],
      }),
      tanstackStart(),
      viteReact(),
      tailwindcss(),
      nitroPlugin,
    ],
  };
});
