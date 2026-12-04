import { readFileSync } from "node:fs";
import { resolve } from "node:path";
import { describe, expect, it } from "vitest";

const migration = readFileSync(
  resolve(process.cwd(), "drizzle", "migrations", "0011_public_unverified_report_claims.sql"),
  "utf8",
);

describe("public unverified report claims migration", () => {
  it("unlinks legacy unverified claims without deleting reports or student records", () => {
    expect(migration).toMatch(/alter column student_id drop not null/i);
    expect(migration).toMatch(
      /set student_id = null[\s\S]+where student_identity_verified = false/i,
    );
    expect(migration).toMatch(/student_name = 'Unverified reporter'/i);
    expect(migration).toMatch(/student_identity_verified or student_id is null/i);
    expect(migration).not.toMatch(/delete from public\.(students|maintenance_reports)\b/i);
  });

  it("stores public claims separately and prevents account linking", () => {
    for (const column of [
      "claimed_student_number",
      "claimed_room_number",
      "claimed_first_name",
      "claimed_surname",
    ]) {
      expect(migration).toMatch(new RegExp(`add column ${column} text`, "i"));
      expect(migration).toMatch(
        new RegExp(`new\\.${column} is distinct from old\\.${column}`, "i"),
      );
    }
    expect(migration).toMatch(
      /new\.student_id is not null[\s\S]+new\.student_identity_verified is distinct from false/i,
    );
    expect(migration).toMatch(
      /new\.student_id is not null[\s\S]+unverified public report claims cannot be linked/i,
    );
    expect(migration).toMatch(
      /if new\.student_id is null[\s\S]+delete from public\.maintenance_report_student_details/i,
    );
  });

  it("keeps claims role-scoped and gives reference tracking separate rate limits", () => {
    expect(migration).toMatch(
      /grant select \([\s\S]*claimed_student_number[\s\S]*\) on public\.maintenance_reports to authenticated/i,
    );
    expect(migration).toMatch(/'ip-track'[\s\S]*'reference-track'/i);
    expect(migration).toMatch(/return v_ip_attempts <= 20 and v_claim_attempts <= 10/i);
    expect(migration).toMatch(
      /revoke all on function public\.claim_student_report_submission\(text, text, text\)[\s\S]*from public, anon, authenticated/i,
    );
    expect(migration).toMatch(
      /grant execute on function public\.claim_student_report_submission\(text, text, text\)[\s\S]*to service_role/i,
    );
  });
});
