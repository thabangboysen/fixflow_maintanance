import { z } from "zod";

export const studentNumberSchema = z
  .string()
  .trim()
  .regex(/^\d{9}$/, "Enter your 9-digit student number.");
