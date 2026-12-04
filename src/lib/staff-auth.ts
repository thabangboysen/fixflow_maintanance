import { z } from "zod";

export type AppRole = "student" | "staff" | "management" | "admin";

export const staffPasswordSchema = z.object({
  email: z.string().trim().email().max(120),
  password: z.string().min(1, "Enter your password.").max(100),
});

export const staffPasswordSetupSchema = z.object({
  email: z.string().trim().email().max(120),
});

export const newStaffPasswordSchema = z
  .object({
    password: z
      .string()
      .min(8, "Use at least 8 characters.")
      .max(72, "Use 72 characters or fewer."),
    confirm: z.string(),
  })
  .refine((v) => v.password === v.confirm, {
    message: "The passwords do not match.",
    path: ["confirm"],
  });

export function staffRoles(role: "admin" | "management" | "staff"): readonly AppRole[] {
  return role === "admin" ? ["admin", "management"] : [role];
}
