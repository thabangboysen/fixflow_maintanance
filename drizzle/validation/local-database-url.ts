const LOCAL_DATABASE_AUTHORITY = "127.0.0.1:54322";

export function validateLocalDatabaseUrl(connectionString: string | undefined): string {
  if (!connectionString || connectionString.trim() === "") {
    throw new Error("SUPABASE_LOCAL_DB_URL is required for local migration testing.");
  }

  let databaseUrl: URL;
  try {
    databaseUrl = new URL(connectionString);
  } catch {
    throw new Error("SUPABASE_LOCAL_DB_URL must be a valid PostgreSQL URL.");
  }

  const authorityMatch = /^[a-z][a-z\d+.-]*:\/\/([^/?#]*)/i.exec(connectionString);
  const authority = authorityMatch?.[1] ?? "";
  const hostAndPort = authority.slice(authority.lastIndexOf("@") + 1);

  if (
    !["postgres:", "postgresql:"].includes(databaseUrl.protocol) ||
    databaseUrl.hostname !== "127.0.0.1" ||
    databaseUrl.port !== "54322" ||
    hostAndPort !== LOCAL_DATABASE_AUTHORITY ||
    databaseUrl.search !== "" ||
    databaseUrl.hash !== ""
  ) {
    throw new Error(
      "SUPABASE_LOCAL_DB_URL must be a PostgreSQL URL for 127.0.0.1:54322 without connection overrides.",
    );
  }

  return connectionString;
}
