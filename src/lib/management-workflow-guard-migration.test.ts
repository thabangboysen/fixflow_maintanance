import { readFileSync } from "node:fs";
import { resolve } from "node:path";
import { describe, expect, it } from "vitest";

const migration = readFileSync(
  resolve(
    process.cwd(),
    "drizzle",
    "migrations",
    "0006_phase6_management_workflow_guard_hardening.sql",
  ),
  "utf8",
);
const previousWorkflowMigration = readFileSync(
  resolve(process.cwd(), "drizzle", "migrations", "0003_phase3_maintenance_workflow.sql"),
  "utf8",
);

const guardDefinition = migration.match(
  /create or replace function public\.guard_maintenance_report_write\(\)[\s\S]*?\n\$\$;/i,
)?.[0];
const workflowFunctions = [
  "management_acknowledge_report",
  "management_assign_report",
  "management_update_priority",
  "management_verify_report",
  "acknowledge_assigned_report",
  "update_assigned_report",
];

const protectedColumns = [
  "id",
  "report_reference",
  "student_id",
  "student_number",
  "student_name",
  "category",
  "description",
  "photo_path",
  "residence",
  "block_name",
  "unit_number",
  "room_name",
  "priority",
  "status",
  "assigned_staff_id",
  "assigned_at",
  "staff_notes",
  "completion_photo_path",
  "created_at",
  "updated_at",
  "completed_at",
  "staff_acknowledged_at",
  "closed_at",
  "closed_by",
  "verified_at",
  "verified_by",
  "reopened_at",
  "reopened_by",
];

function getFunctionDefinition(source: string, functionName: string): string {
  const definition = source.match(
    new RegExp(`create or replace function public\\.${functionName}\\([\\s\\S]*?\\n\\$\\$;`, "i"),
  )?.[0];
  if (!definition) {
    throw new Error(`Missing definition for public.${functionName}`);
  }
  return definition;
}

function normalizeWorkflowDefinition(definition: string): string {
  return definition
    .replace(
      /^\s*perform set_config\('fixflow\.(?:management|assigned)_report_update',\s*'on',\s*true\);\s*$/gim,
      "",
    )
    .replace(/\s+/g, " ")
    .trim()
    .toLowerCase();
}

describe("management workflow guard migration", () => {
  it("revokes client report updates and retains only the student photo update grant", () => {
    expect(migration).toMatch(
      /revoke update on table public\.maintenance_reports from public, anon, authenticated;/i,
    );

    const columnRevoke = migration.match(
      /revoke update\s*\(([^)]+)\)\s*on table public\.maintenance_reports from public, anon, authenticated;/i,
    );
    const revokedColumnList = columnRevoke?.[1];
    if (!revokedColumnList) {
      throw new Error("Missing authenticated maintenance report column revocation.");
    }

    const revokedColumns = new Set(
      revokedColumnList.split(",").map((column) => column.trim().toLowerCase()),
    );
    for (const column of protectedColumns) {
      expect(revokedColumns.has(column)).toBe(true);
    }

    const updateGrants = Array.from(
      migration.matchAll(
        /grant update\s*\(([^)]+)\)\s*on table public\.maintenance_reports to authenticated;/gi,
      ),
      (match) => {
        const grantedColumnList = match[1];
        if (!grantedColumnList) {
          throw new Error("Missing authenticated maintenance report column grant.");
        }
        return grantedColumnList.split(",").map((column) => column.trim().toLowerCase());
      },
    );
    expect(updateGrants).toEqual([["photo_path"]]);
  });

  it("does not use caller-settable settings as guard authorization", () => {
    expect(guardDefinition).toBeDefined();
    expect(guardDefinition).not.toMatch(
      /current_setting|set_config|fixflow\.(?:management|assigned)_report_update/i,
    );
    expect(guardDefinition).toContain(
      "old.assigned_staff_id is distinct from public.current_staff_id()",
    );
    expect(guardDefinition).toContain("public.is_office(auth.uid())");
  });

  it("preserves checked management and staff workflow RPCs without GUC authorization", () => {
    for (const functionName of workflowFunctions) {
      expect(normalizeWorkflowDefinition(getFunctionDefinition(migration, functionName))).toBe(
        normalizeWorkflowDefinition(getFunctionDefinition(previousWorkflowMigration, functionName)),
      );
    }
    expect(migration).not.toMatch(/set_config\s*\(|current_setting\s*\(/i);
  });
});
