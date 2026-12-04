import { describe, expect, it } from "vitest";
import { publicStudentReportClaimSchema } from "./public-student-report";

describe("public student report claims", () => {
  it("accepts unregistered-looking student and room values without directory lookups", () => {
    expect(
      publicStudentReportClaimSchema.parse({
        studentNumber: "fictional-001",
        roomNumber: "Nowhere 999",
        firstName: "  Alex  ",
        surname: "Example",
      }),
    ).toEqual({
      studentNumber: "fictional-001",
      roomNumber: "Nowhere 999",
      firstName: "Alex",
      surname: "Example",
    });
  });

  it("normalizes control characters and whitespace in submitted claims", () => {
    expect(
      publicStudentReportClaimSchema.parse({
        studentNumber: "  123\u0000456 ",
        roomNumber: " A\n101 ",
        firstName: " Ada\t ",
        surname: " O'Neil ",
      }),
    ).toEqual({
      studentNumber: "123 456",
      roomNumber: "A 101",
      firstName: "Ada",
      surname: "O'Neil",
    });
  });

  it("rejects missing and overlong required fields", () => {
    const validClaim = {
      studentNumber: "fictional-001",
      roomNumber: "Nowhere 999",
      firstName: "Alex",
      surname: "Example",
    };
    for (const field of ["studentNumber", "roomNumber", "firstName", "surname"] as const) {
      expect(
        publicStudentReportClaimSchema.safeParse({ ...validClaim, [field]: "   " }).success,
      ).toBe(false);
    }

    for (const [field, length] of [
      ["studentNumber", 33],
      ["roomNumber", 41],
      ["firstName", 81],
      ["surname", 81],
    ] as const) {
      expect(
        publicStudentReportClaimSchema.safeParse({
          ...validClaim,
          [field]: "X".repeat(length),
        }).success,
      ).toBe(false);
    }
  });
});
