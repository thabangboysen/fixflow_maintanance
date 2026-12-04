import { createServerFn } from "@tanstack/react-start";
import { z } from "zod";
import { requireSupabaseAuth } from "@/integrations/supabase/auth-middleware";

const sanitizeStaffPhotoSchema = z.object({
  reportId: z.string().uuid(),
  path: z.string().trim().min(1).max(500),
});

export const sanitizeStaffCompletionPhoto = createServerFn({ method: "POST" })
  .middleware([requireSupabaseAuth])
  .inputValidator((data) => sanitizeStaffPhotoSchema.parse(data))
  .handler(async ({ data, context }) => {
    const { data: roleRows, error: roleError } = await context.supabase
      .from("user_roles")
      .select("role")
      .eq("user_id", context.userId);
    if (roleError) throw new Error("Could not verify your account permissions.");
    if (!(roleRows ?? []).some((row) => row.role === "staff")) {
      throw new Error("An active maintenance staff account is required.");
    }

    const { data: staff, error: staffError } = await context.supabase
      .from("staff_accounts")
      .select("id, active, role")
      .eq("user_id", context.userId)
      .maybeSingle();
    if (staffError) throw new Error("Could not verify your maintenance staff account.");
    if (!staff || !staff.active || staff.role !== "staff") {
      throw new Error("An active maintenance staff account is required.");
    }

    const expectedPath = new RegExp(
      `^${context.userId}/work-${data.reportId}-[0-9]+\\.(jpe?g|png|webp)$`,
      "i",
    );
    if (!expectedPath.test(data.path)) {
      throw new Error("The photo path is not valid for this assigned report.");
    }

    const { data: report, error: reportError } = await context.supabase
      .from("maintenance_reports")
      .select("id")
      .eq("id", data.reportId)
      .eq("assigned_staff_id", staff.id)
      .maybeSingle();
    if (reportError) throw new Error("Could not verify report assignment.");
    if (!report) throw new Error("This report is not assigned to your account.");

    const { sanitizeUploadedReportPhoto } = await import("./report-photo.server");
    await sanitizeUploadedReportPhoto(data.path);
    return { ok: true };
  });
