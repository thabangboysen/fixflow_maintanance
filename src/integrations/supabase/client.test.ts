import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { createClient } from "@supabase/supabase-js";

vi.mock("@supabase/supabase-js", async (importOriginal) => {
  const actual = await importOriginal<typeof import("@supabase/supabase-js")>();
  return {
    ...actual,
    createClient: vi.fn(actual.createClient),
  };
});

beforeEach(() => {
  vi.resetModules();
  vi.mocked(createClient).mockClear();
});

afterEach(() => {
  vi.unstubAllEnvs();
  vi.resetModules();
});

describe("browser Supabase client configuration", () => {
  it("allows unrelated routes to load without Supabase config and fails on use", async () => {
    vi.stubEnv("VITE_SUPABASE_URL", "");
    vi.stubEnv("VITE_SUPABASE_PUBLISHABLE_KEY", "");

    const { getSupabaseClient } = await import("./client");

    expect(createClient).not.toHaveBeenCalled();
    expect(() => getSupabaseClient()).toThrow(
      "Missing required browser environment variable(s): VITE_SUPABASE_URL, VITE_SUPABASE_PUBLISHABLE_KEY.",
    );
    expect(createClient).not.toHaveBeenCalled();
  });

  it("initializes on first use and reuses the client across calls and imports", async () => {
    vi.stubEnv("VITE_SUPABASE_URL", "http://127.0.0.1:54321");
    vi.stubEnv("VITE_SUPABASE_PUBLISHABLE_KEY", "test-publishable-key");

    const { getSupabaseClient } = await import("./client");
    expect(createClient).not.toHaveBeenCalled();

    const client = getSupabaseClient();

    expect(createClient).toHaveBeenCalledTimes(1);
    expect(createClient).toHaveBeenCalledWith("http://127.0.0.1:54321", "test-publishable-key", {
      auth: { persistSession: true, autoRefreshToken: true },
    });
    expect(getSupabaseClient()).toBe(client);

    const reimported = await import("./client");
    expect(reimported.getSupabaseClient()).toBe(client);
    expect(createClient).toHaveBeenCalledTimes(1);
  });
});
