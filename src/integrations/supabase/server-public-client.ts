import { createClient } from "@supabase/supabase-js";
import type { Database } from "./types";

export function createSupabasePublicServerClient(fetchImplementation: typeof fetch = fetch) {
  const url = process.env["SUPABASE_URL"];
  const key = process.env["SUPABASE_PUBLISHABLE_KEY"];
  if (!url || !key) {
    const missing = [
      ...(!url ? ["SUPABASE_URL"] : []),
      ...(!key ? ["SUPABASE_PUBLISHABLE_KEY"] : []),
    ];
    throw new Error(`Missing required server environment variable(s): ${missing.join(", ")}.`);
  }

  return createClient<Database>(url, key, {
    global: { fetch: fetchImplementation },
    auth: { storage: undefined, persistSession: false, autoRefreshToken: false },
  });
}
