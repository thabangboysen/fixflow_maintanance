let sql;

try {
  const url = process.env.SUPABASE_DB_MIGRATION_URL;
  if (!url) throw new Error("Missing database URL");

  const postgres = (await import("postgres")).default;
  sql = postgres(url, {
    ssl: "require",
    max: 1,
    connect_timeout: 10,
  });

  const [history] = await sql`
    SELECT to_regclass('drizzle.__drizzle_migrations') IS NOT NULL AS exists
  `;

  if (!history.exists) {
    console.log("MIGRATION HISTORY TABLE NOT FOUND");
  } else {
    const [result] = await sql`
      SELECT
        COUNT(*)::int AS applied_migrations,
        MIN(created_at)::text AS first_migration,
        MAX(created_at)::text AS last_migration
      FROM drizzle.__drizzle_migrations
    `;

    console.log("MIGRATION HISTORY:");
    console.log(JSON.stringify(result));
  }

  const tables = await sql`
    SELECT table_name
    FROM information_schema.tables
    WHERE table_schema = 'public'
      AND table_name IN (
        'maintenance_reports',
        'students',
        'staff_accounts',
        'profiles',
        'user_roles',
        'notifications'
      )
    ORDER BY table_name
  `;

  console.log("FIXFLOW TABLES:");
  console.log(JSON.stringify(tables.map((row) => row.table_name)));
} catch (error) {
  console.error("Verification failed.");
  console.error("Error type:", error?.name ?? "Unknown");
  console.error("Error code:", error?.code ?? "Not available");
  process.exitCode = 1;
} finally {
  if (sql) await sql.end({ timeout: 5 });
}
