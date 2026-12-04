import { describe, expect, it } from "vitest";
import { resolveStudentImportContact } from "./student-import";

describe("student directory imports", () => {
  it("requires a real contact email for newly imported students", () => {
    expect(() => resolveStudentImportContact(null, {})).toThrow(/personal email/i);
    expect(resolveStudentImportContact(null, { email: "New@Example.edu" })).toEqual({
      email: "new@example.edu",
      phone: null,
    });
  });

  it("preserves existing contact data when optional columns are omitted", () => {
    expect(
      resolveStudentImportContact(
        { email: "student@example.edu", phone: "555-0100", user_id: null },
        {},
      ),
    ).toEqual({ email: "student@example.edu", phone: "555-0100" });
  });

  it("does not change the email of an already linked account", () => {
    expect(() =>
      resolveStudentImportContact(
        { email: "student@example.edu", phone: null, user_id: "auth-user" },
        { email: "new@example.edu" },
      ),
    ).toThrow(/linked student's email/i);
  });
});
