import { createFileRoute, Outlet, redirect } from "@tanstack/react-router";
import { getSupabaseClient } from "@/integrations/supabase/client";
import { StaffLogin, type Portal } from "@/components/StaffLogin";
import { canAccessPortal } from "@/lib/access-control";

const PORTAL_PATHS: Record<string, Portal> = {
  "/admin": "admin",
  "/management": "management",
  "/staff": "staff",
};

export const Route = createFileRoute("/_authenticated")({
  ssr: false,
  beforeLoad: async ({ location }) => {
    const { data, error } = await getSupabaseClient().auth.getUser();
    const portal = PORTAL_PATHS[location.pathname.replace(/\/$/, "")];
    if (error || !data.user) {
      // Staff portals show their own sign-in page instead of redirecting.
      if (portal) return { user: null, portal };
      throw redirect({ to: "/auth" });
    }

    if (portal) {
      const { data: roleRows, error: roleError } = await getSupabaseClient()
        .from("user_roles")
        .select("role")
        .eq("user_id", data.user.id);
      if (roleError) throw new Error("Could not verify your portal permissions.");
      const roles = (roleRows ?? []).map((row) => row.role);
      if (!canAccessPortal(roles, portal)) {
        const destination = canAccessPortal(roles, "admin")
          ? "/admin"
          : canAccessPortal(roles, "management")
            ? "/management"
            : canAccessPortal(roles, "staff")
              ? "/staff"
              : roles.includes("student")
                ? "/report"
                : "/auth";
        throw redirect({ to: destination });
      }
    }

    return { user: data.user, portal: null };
  },
  component: AuthenticatedLayout,
});

function AuthenticatedLayout() {
  const { user, portal } = Route.useRouteContext();
  if (!user && portal) return <StaffLogin portal={portal} />;
  return <Outlet />;
}
