let sql;

try {
  const url = process.env.SUPABASE_DB_MIGRATION_URL;

  if (!url) {
    throw new Error("Missing database URL");
  }

  const postgres = (await import("postgres")).default;

  sql = postgres(url, {
    ssl: "require",
    max: 1,
    connect_timeout: 10,
  });

  const [row] = await sql`
    SELECT
      1 AS ok,
      current_database() AS database_name,
      current_user AS user_name
  `;

  console.log(JSON.stringify(row));
} catch (error) {
  console.error("Connection test failed.");
  console.error("Error type:", error?.name ?? "Unknown");
  console.error("Error code:", error?.code ?? "Not available");
  process.exitCode = 1;
} finally {
  if (sql) {
    await sql.end({ timeout: 5 });
  }
}
