import { defineConfig } from "drizzle-kit";
import { validateLocalDatabaseUrl } from "./drizzle/validation/local-database-url";

const connectionString = validateLocalDatabaseUrl(process.env["SUPABASE_LOCAL_DB_URL"]);

export default defineConfig({
  dialect: "postgresql",
  schema: "./drizzle/schema.ts",
  out: "./drizzle/migrations",
  dbCredentials: {
    url: connectionString,
  },
});
