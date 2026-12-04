import { describe, expect, it } from "vitest";
import { studentNumberSchema } from "./student-number";

describe("student number validation", () => {
  it("accepts a trimmed nine-digit student number and rejects other input", () => {
    expect(studentNumberSchema.parse(" 240371952 ")).toBe("240371952");
    expect(studentNumberSchema.safeParse("24037195").success).toBe(false);
    expect(studentNumberSchema.safeParse("24037195a").success).toBe(false);
  });
});
