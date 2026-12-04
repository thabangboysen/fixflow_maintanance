import { readdirSync, readFileSync } from "node:fs";
import { resolve } from "node:path";
import { describe, expect, it } from "vitest";

const migrationDirectory = resolve(process.cwd(), "drizzle", "migrations");
const journalPath = resolve(migrationDirectory, "meta", "_journal.json");
const journal = JSON.parse(readFileSync(journalPath, "utf8")) as {
  entries: Array<{
    idx: number;
    version: string;
    when: number;
    tag: string;
    breakpoints: boolean;
  }>;
};
const migrationTags = readdirSync(migrationDirectory)
  .filter((name) => /^\d{4}_.+\.sql$/.test(name))
  .map((name) => name.slice(0, -".sql".length))
  .sort();

describe("Drizzle migration journal", () => {
  it("registers every SQL migration exactly once and only references existing files", () => {
    const journalTags = journal.entries.map((entry) => entry.tag);

    expect(journalTags).toEqual(migrationTags);
    for (const tag of journalTags) {
      expect(readFileSync(resolve(migrationDirectory, `${tag}.sql`), "utf8")).not.toBe("");
    }
  });

  it("keeps journal indices sequential and timestamps chronological", () => {
    expect(journal.entries.map((entry) => entry.idx)).toEqual(
      journal.entries.map((_, index) => index),
    );
    expect(journal.entries.every((entry) => entry.version === "7")).toBe(true);
    expect(journal.entries.every((entry) => entry.breakpoints)).toBe(true);
    expect(
      journal.entries.every(
        (entry, index) => index === 0 || entry.when > journal.entries[index - 1]!.when,
      ),
    ).toBe(true);
  });

  it("preserves historical migrations and registers the forward-only reporting migration", () => {
    expect(journal.entries[8]).toMatchObject({
      idx: 8,
      version: "7",
      tag: "0008_student_otp_abuse_protection",
      breakpoints: true,
    });
    expect(journal.entries[9]).toMatchObject({
      idx: 9,
      version: "7",
      tag: "0009_student_otp_recovery_hardening",
      breakpoints: true,
    });
    expect(journal.entries[10]).toMatchObject({
      idx: 10,
      version: "7",
      tag: "0010_student_unverified_reporting",
      breakpoints: true,
    });
    expect(journal.entries[11]).toMatchObject({
      idx: 11,
      version: "7",
      tag: "0011_public_unverified_report_claims",
      breakpoints: true,
    });
  });
});
