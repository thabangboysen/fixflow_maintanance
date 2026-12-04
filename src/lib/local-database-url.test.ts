import { describe, expect, it } from "vitest";
import { validateLocalDatabaseUrl } from "../../drizzle/validation/local-database-url";

describe("validateLocalDatabaseUrl", () => {
  it("accepts a local PostgreSQL URL", () => {
    const url = "postgresql://postgres:postgres@127.0.0.1:54322/postgres";

    expect(validateLocalDatabaseUrl(url)).toBe(url);
  });

  it("accepts the postgres protocol", () => {
    const url = "postgres://postgres:postgres@127.0.0.1:54322/postgres";

    expect(validateLocalDatabaseUrl(url)).toBe(url);
  });

  it("rejects a missing URL", () => {
    expect(() => validateLocalDatabaseUrl(undefined)).toThrow("SUPABASE_LOCAL_DB_URL is required");
  });

  it("rejects an empty URL", () => {
    expect(() => validateLocalDatabaseUrl("")).toThrow("SUPABASE_LOCAL_DB_URL is required");
  });

  it("rejects a malformed URL", () => {
    expect(() => validateLocalDatabaseUrl("not-a-database-url")).toThrow("valid PostgreSQL URL");
  });

  it("rejects a hosted Supabase hostname", () => {
    expect(() =>
      validateLocalDatabaseUrl(
        "postgresql://postgres:secret@db.example.supabase.co:54322/postgres",
      ),
    ).toThrow("127.0.0.1:54322");
  });

  it("rejects localhost", () => {
    expect(() =>
      validateLocalDatabaseUrl("postgresql://postgres:postgres@localhost:54322/postgres"),
    ).toThrow("127.0.0.1:54322");
  });

  it("rejects IPv6 loopback", () => {
    expect(() =>
      validateLocalDatabaseUrl("postgresql://postgres:postgres@[::1]:54322/postgres"),
    ).toThrow("127.0.0.1:54322");
  });

  it("rejects an incorrect port", () => {
    expect(() =>
      validateLocalDatabaseUrl("postgresql://postgres:postgres@127.0.0.1:5432/postgres"),
    ).toThrow("127.0.0.1:54322");
  });

  it("rejects a non-PostgreSQL protocol", () => {
    expect(() =>
      validateLocalDatabaseUrl("https://postgres:postgres@127.0.0.1:54322/postgres"),
    ).toThrow("127.0.0.1:54322");
  });

  it("rejects another IP address", () => {
    expect(() =>
      validateLocalDatabaseUrl("postgresql://postgres:postgres@127.0.0.2:54322/postgres"),
    ).toThrow("127.0.0.1:54322");
  });

  it("rejects alternate numeric spellings of the loopback host", () => {
    expect(() =>
      validateLocalDatabaseUrl("postgresql://postgres:postgres@127.1:54322/postgres"),
    ).toThrow("127.0.0.1:54322");
  });

  it("rejects connection parameters that could override the host", () => {
    expect(() =>
      validateLocalDatabaseUrl(
        "postgresql://postgres:postgres@127.0.0.1:54322/postgres?host=db.example.supabase.co",
      ),
    ).toThrow("without connection overrides");
  });
});
