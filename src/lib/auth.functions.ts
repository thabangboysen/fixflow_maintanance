import { createServerFn } from "@tanstack/react-start";
import { z } from "zod";
import { createSupabasePublicServerClient } from "@/integrations/supabase/server-public-client";
import { getAppOrigin } from "@/integrations/supabase/server-config";
import {
  staffPasswordSchema,
  staffPasswordSetupSchema,
  staffRoles,
  type AppRole,
} from "./staff-auth";

const emailSchema = z.object({
  email: z.string().trim().email("Enter a valid email address.").max(120),
});

async function resolveStaffEmail(email: string) {
  const { supabaseAdmin } = await import("@/integrations/supabase/client.server");
  const { data, error } = await supabaseAdmin
    .from("staff_accounts")
    .select("email, active, full_name")
    .ilike("email", email.replace(/[\\%_]/g, "\\$&"))
    .maybeSingle();
  if (error) throw new Error("Could not verify the staff account. Please try again.");
  if (!data) throw new Error("That email address is not registered on the staff portal.");
  if (!data.active) throw new Error("This account has been deactivated.");
  return data.email;
}

async function assertStaffIdentity(
  supabaseAdmin: Awaited<typeof import("@/integrations/supabase/client.server")>["supabaseAdmin"],
  userId: string,
  staffId: string,
  role: Exclude<AppRole, "student">,
) {
  const [staffLink, studentLink, profile, roleRows] = await Promise.all([
    supabaseAdmin.from("staff_accounts").select("id").eq("user_id", userId).maybeSingle(),
    supabaseAdmin.from("students").select("id").eq("user_id", userId).maybeSingle(),
    supabaseAdmin
      .from("profiles")
      .select("role, student_id, staff_id")
      .eq("id", userId)
      .maybeSingle(),
    supabaseAdmin.from("user_roles").select("role").eq("user_id", userId),
  ]);
  if (staffLink.error || studentLink.error || profile.error || roleRows.error) {
    throw new Error("Could not verify your account permissions.");
  }
  if (staffLink.data && staffLink.data.id !== staffId) {
    throw new Error("This account is already linked to another staff profile.");
  }
  if (studentLink.data) {
    throw new Error("This account is already linked to a student profile.");
  }

  const expectedRoles = staffRoles(role);
  const linkedToThisStaff = staffLink.data?.id === staffId || profile.data?.staff_id === staffId;
  if (
    profile.data &&
    (profile.data.student_id !== null ||
      (profile.data.staff_id !== null && profile.data.staff_id !== staffId) ||
      profile.data.role === "student" ||
      (!linkedToThisStaff && !expectedRoles.includes(profile.data.role)))
  ) {
    throw new Error("This account already has a conflicting profile.");
  }
  if (
    (roleRows.data ?? []).some(
      ({ role: existingRole }) =>
        existingRole === "student" || (!linkedToThisStaff && !expectedRoles.includes(existingRole)),
    )
  ) {
    throw new Error("This account already has conflicting permissions.");
  }
}

async function synchronizeStaffRoles(
  supabaseAdmin: Awaited<typeof import("@/integrations/supabase/client.server")>["supabaseAdmin"],
  userId: string,
  role: Exclude<AppRole, "student">,
) {
  const roles = staffRoles(role);
  for (const grantedRole of roles) {
    const { error } = await supabaseAdmin
      .from("user_roles")
      .upsert({ user_id: userId, role: grantedRole }, { onConflict: "user_id,role" });
    if (error) throw new Error("Could not load your staff permissions.");
  }
  for (const existingRole of ["staff", "management", "admin"] as const) {
    if (roles.includes(existingRole)) continue;
    const { error } = await supabaseAdmin
      .from("user_roles")
      .delete()
      .eq("user_id", userId)
      .eq("role", existingRole);
    if (error) throw new Error("Could not load your staff permissions.");
  }
}

function maskEmail(email: string) {
  const [name = "", domain = ""] = email.split("@");
  const visible = name.slice(0, 2);
  return `${visible}${"*".repeat(Math.max(name.length - 2, 2))}@${domain}`;
}

export const requestLoginCode = createServerFn({ method: "POST" })
  .inputValidator((data) => emailSchema.parse(data))
  .handler(async ({ data }) => {
    const email = await resolveStaffEmail(data.email);
    const { error } = await createSupabasePublicServerClient().auth.signInWithOtp({
      email,
      options: { shouldCreateUser: true },
    });
    if (error) throw new Error(error.message);
    return { maskedEmail: maskEmail(email) };
  });

export const verifyLoginCode = createServerFn({ method: "POST" })
  .inputValidator((data) =>
    emailSchema.extend({ code: z.string().trim().min(6).max(10) }).parse(data),
  )
  .handler(async ({ data }) => {
    const email = await resolveStaffEmail(data.email);
    const { data: result, error } = await createSupabasePublicServerClient().auth.verifyOtp({
      email,
      token: data.code,
      type: "email",
    });
    if (error || !result.session) {
      throw new Error("That code is not valid or has expired. Request a new one.");
    }

    // Link the auth user to its staff directory record.
    const { supabaseAdmin } = await import("@/integrations/supabase/client.server");
    const userId = result.session.user.id;
    const { data: staff, error: staffError } = await supabaseAdmin
      .from("staff_accounts")
      .select("id, full_name, role, user_id")
      .ilike("email", email.replace(/[\\%_]/g, "\\$&"))
      .eq("active", true)
      .maybeSingle();
    if (staffError) throw new Error("Could not verify your staff account.");
    if (!staff) throw new Error("That email address is not registered on the staff portal.");
    if (staff.role === "student") throw new Error("This is not a staff account.");
    if (staff.user_id && staff.user_id !== userId) {
      throw new Error("This staff directory record is linked to another account.");
    }
    await assertStaffIdentity(supabaseAdmin, userId, staff.id, staff.role);

    if (!staff.user_id) {
      const { data: linked, error: linkError } = await supabaseAdmin
        .from("staff_accounts")
        .update({ user_id: userId })
        .eq("id", staff.id)
        .is("user_id", null)
        .select("id")
        .maybeSingle();
      if (linkError || !linked) throw new Error("Could not link your staff account.");
    }
    const { error: profileError } = await supabaseAdmin.from("profiles").upsert({
      id: userId,
      email,
      full_name: staff.full_name,
      role: staff.role,
      staff_id: staff.id,
      student_id: null,
    });
    if (profileError) throw new Error("Could not load your staff profile.");
    await synchronizeStaffRoles(supabaseAdmin, userId, staff.role);

    return {
      access_token: result.session.access_token,
      refresh_token: result.session.refresh_token,
    };
  });

export const passwordSignIn = createServerFn({ method: "POST" })
  .inputValidator((data) => staffPasswordSchema.parse(data))
  .handler(async ({ data }) => {
    const email = await resolveStaffEmail(data.email);
    const client = createSupabasePublicServerClient();
    const { data: result, error } = await client.auth.signInWithPassword({
      email,
      password: data.password,
    });

    if (error || !result.session) throw new Error("Incorrect email or password.");

    const { supabaseAdmin } = await import("@/integrations/supabase/client.server");
    const userId = result.session.user.id;
    const { data: staff, error: staffError } = await supabaseAdmin
      .from("staff_accounts")
      .select("id, full_name, role, user_id")
      .ilike("email", email.replace(/[\\%_]/g, "\\$&"))
      .eq("active", true)
      .maybeSingle();
    if (staffError) throw new Error("Could not verify your staff account.");
    if (!staff) throw new Error("This staff account is not active.");
    if (staff.role === "student") throw new Error("This is not a staff account.");
    if (staff.user_id && staff.user_id !== userId) {
      throw new Error("This staff directory record is linked to another account.");
    }

    await assertStaffIdentity(supabaseAdmin, userId, staff.id, staff.role);
    if (!staff.user_id) {
      const { data: linked, error: linkError } = await supabaseAdmin
        .from("staff_accounts")
        .update({ user_id: userId })
        .eq("id", staff.id)
        .is("user_id", null)
        .select("id")
        .maybeSingle();
      if (linkError || !linked) {
        throw new Error("Could not link your staff account. Please try again.");
      }
    }
    const { error: profileError } = await supabaseAdmin.from("profiles").upsert({
      id: userId,
      email,
      full_name: staff.full_name,
      role: staff.role,
      staff_id: staff.id,
      student_id: null,
    });
    if (profileError) throw new Error("Could not load your staff profile. Please try again.");

    // Permissions always mirror the protected staff directory: grant the
    // directory roles and revoke any stale ones left from an earlier role.
    await synchronizeStaffRoles(supabaseAdmin, userId, staff.role);
    return {
      access_token: result.session.access_token,
      refresh_token: result.session.refresh_token,
    };
  });

export const requestStaffPasswordLink = createServerFn({ method: "POST" })
  .inputValidator((data) => staffPasswordSetupSchema.parse(data))
  .handler(async ({ data }) => {
    const appOrigin = getAppOrigin();
    const email = await resolveStaffEmail(data.email);
    // Only registered directory emails can be provisioned. No roles or session
    // are issued here: the recovery email verifies mailbox ownership first.
    const { supabaseAdmin } = await import("@/integrations/supabase/client.server");
    const { error: createError } = await supabaseAdmin.auth.admin.createUser({
      email,
      email_confirm: false,
    });
    if (createError && !["email_exists", "user_already_exists"].includes(createError.code ?? "")) {
      throw new Error("Could not prepare your staff account. Please try again.");
    }
    const { error } = await createSupabasePublicServerClient().auth.resetPasswordForEmail(email, {
      redirectTo: `${appOrigin}/reset-password`,
    });
    if (error) throw new Error(error.message);
    return { ok: true };
  });
