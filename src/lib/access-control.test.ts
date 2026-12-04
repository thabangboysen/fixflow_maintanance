import { describe, expect, it } from "vitest";
import {
  assertStudentAccess,
  assertStudentReportOwnership,
  canAccessPortal,
} from "./access-control";

const linkedStudent = {
  id: "student-1",
  email: "student@example.edu",
  active: true,
  user_id: "auth-student-1",
};

describe("student report access", () => {
  it("rejects unauthenticated report tracking", () => {
    expect(() => assertStudentAccess(null, ["student"], linkedStudent)).toThrow();
  });

  it("rejects a student account linked to someone else's record", () => {
    expect(() => assertStudentAccess("auth-student-2", ["student"], linkedStudent)).toThrow();
  });

  it("rejects report submission when the account lacks the student role", () => {
    expect(() => assertStudentAccess("auth-student-1", ["staff"], linkedStudent)).toThrow();
  });

  it("requires the linked student record to remain active", () => {
    expect(() =>
      assertStudentAccess("auth-student-1", ["student"], {
        ...linkedStudent,
        active: false,
      }),
    ).toThrow();
  });

  it("rejects cross-student report tracking", () => {
    expect(() => assertStudentReportOwnership("student-1", "student-2")).toThrow();
  });

  it("allows a report owned by the authenticated student's record", () => {
    expect(assertStudentReportOwnership("student-1", "student-1")).toBe(true);
  });
});

describe("portal role access", () => {
  it("restricts staff, management and admin portals to their intended roles", () => {
    expect(canAccessPortal(["student"], "staff")).toBe(false);
    expect(canAccessPortal(["student"], "management")).toBe(false);
    expect(canAccessPortal(["staff"], "management")).toBe(false);
    expect(canAccessPortal(["staff"], "admin")).toBe(false);
    expect(canAccessPortal(["management"], "admin")).toBe(false);
    expect(canAccessPortal(["management"], "management")).toBe(true);
    expect(canAccessPortal(["admin"], "management")).toBe(true);
    expect(canAccessPortal(["admin"], "admin")).toBe(true);
    expect(canAccessPortal(["staff"], "staff")).toBe(true);
  });
});
