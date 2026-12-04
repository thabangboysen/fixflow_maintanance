import { describe, expect, test } from "vitest";
import {
  newStaffPasswordSchema,
  staffPasswordSchema,
  staffPasswordSetupSchema,
  staffRoles,
} from "./staff-auth";

describe("staff password access", () => {
  test("admin retains both admin and management access", () => {
    expect(staffRoles("admin")).toEqual(["admin", "management"]);
  });
  test("management does not gain admin access", () => {
    expect(staffRoles("management")).toEqual(["management"]);
  });
  test("workers retain worker-only access", () => {
    expect(staffRoles("staff")).toEqual(["staff"]);
  });
  test("email alone cannot sign a staff member in", () => {
    expect(
      staffPasswordSchema.safeParse({ email: "thabangboysen@gmail.com", password: "" }).success,
    ).toBe(false);
  });
  test("password-link requests cannot provide a browser-controlled redirect", () => {
    const result = staffPasswordSetupSchema.safeParse({
      email: "thabangboysen@gmail.com",
      origin: "https://attacker.example",
    });
    expect(result.success).toBe(true);
    if (result.success) expect(result.data).toEqual({ email: "thabangboysen@gmail.com" });
  });
  test("new passwords need at least 8 characters", () => {
    expect(
      newStaffPasswordSchema.safeParse({ password: "short7!", confirm: "short7!" }).success,
    ).toBe(false);
    expect(
      newStaffPasswordSchema.safeParse({ password: "longer88", confirm: "longer88" }).success,
    ).toBe(true);
  });
  test("new password and confirmation must match", () => {
    expect(
      newStaffPasswordSchema.safeParse({ password: "longer88", confirm: "longer89" }).success,
    ).toBe(false);
  });
});
