import { readFileSync } from "node:fs";
import { resolve } from "node:path";
import { describe, expect, it } from "vitest";

const migration = readFileSync(
  resolve(process.cwd(), "drizzle", "migrations", "0010_student_unverified_reporting.sql"),
  "utf8",
);

describe("student reporting retirement migration", () => {
  it("marks new number-only submissions unverified while preserving existing records", () => {
    expect(migration).toMatch(
      /add column student_identity_verified boolean not null default true/i,
    );
    expect(migration).toMatch(
      /student_identity_verified and student_id = public\.current_student_id\(\)/i,
    );
    expect(migration).toMatch(/r\.student_identity_verified\s+and r\.student_id/i);
    expect(migration).not.toMatch(/delete from public\.(students|maintenance_reports)\b/i);
  });

  it("keeps RLS enabled and grants the rate limiter only to the server role", () => {
    expect(migration).toMatch(
      /alter table public\.student_report_rate_limits enable row level security/i,
    );
    expect(migration).toMatch(
      /revoke all on function public\.claim_student_report_submission\(text, text, text\)\s+from public, anon, authenticated/i,
    );
    expect(migration).toMatch(
      /grant execute on function public\.claim_student_report_submission\(text, text, text\)\s+to service_role/i,
    );
    expect(migration).toMatch(/v_ip_attempts <= 20 and v_student_attempts <= 10/i);
    expect(migration).toMatch(/v_ip_attempts <= 10 and v_student_attempts <= 3/i);
  });

  it("retires OTP database objects and keeps the staff auth trigger", () => {
    expect(migration).toMatch(/drop table if exists public\.student_otp_challenges/i);
    expect(migration).toMatch(/drop table if exists public\.student_otp_requests/i);
    expect(migration).toMatch(
      /drop function if exists public\.reserve_student_otp_challenge\(uuid\)/i,
    );
    expect(migration).toMatch(/create or replace function public\.handle_new_user\(\)/i);
    expect(migration).toMatch(/from public\.staff_accounts/i);
    expect(migration).not.toMatch(/from public\.students/i);
  });
});
