import { useEffect, useMemo, useState } from "react";
import { useMutation, useQuery, useQueryClient } from "@tanstack/react-query";
import { Bell, Check, ChevronLeft, ChevronRight, Loader2, Settings } from "lucide-react";
import { toast } from "sonner";
import { Button } from "@/components/ui/button";
import { Popover, PopoverContent, PopoverTrigger } from "@/components/ui/popover";
import { Switch } from "@/components/ui/switch";
import { getSupabaseClient } from "@/integrations/supabase/client";
import type { Database } from "@/integrations/supabase/types";
import {
  NOTIFICATION_EVENTS_BY_ROLE,
  NOTIFICATION_EVENT_LABELS,
  notificationReportHref,
  type NotificationEventType,
  type NotificationRole,
} from "@/lib/notifications";
import { cn } from "@/lib/utils";

type NotificationRow = Database["public"]["Tables"]["notifications"]["Row"];
type AuthState = { loaded: boolean; userId: string | null; error: string | null };
type LiveState = "connecting" | "connected" | "polling";

const PAGE_SIZE = 20;

export function NotificationCenter({
  role,
  className,
}: {
  role: NotificationRole;
  className?: string;
}) {
  const queryClient = useQueryClient();
  const [auth, setAuth] = useState<AuthState>({
    loaded: false,
    userId: null,
    error: null,
  });
  const [liveState, setLiveState] = useState<LiveState>("connecting");
  const [page, setPage] = useState(0);
  const [preferencesOpen, setPreferencesOpen] = useState(false);
  const [popoverOpen, setPopoverOpen] = useState(false);

  useEffect(() => {
    let active = true;
    const { data } = getSupabaseClient().auth.onAuthStateChange((_event, session) => {
      if (!active) return;
      setAuth({ loaded: true, userId: session?.user.id ?? null, error: null });
      setPage(0);
    });

    void getSupabaseClient()
      .auth.getSession()
      .then(({ data: sessionData, error }) => {
        if (!active) return;
        setAuth({
          loaded: true,
          userId: sessionData.session?.user.id ?? null,
          error: error?.message ?? null,
        });
      });

    return () => {
      active = false;
      data.subscription.unsubscribe();
    };
  }, []);

  useEffect(() => {
    if (auth.error) toast.error(`Notifications are unavailable: ${auth.error}`);
  }, [auth.error]);

  const rolesQuery = useQuery({
    queryKey: ["notification-roles", auth.userId],
    enabled: Boolean(auth.userId),
    queryFn: async () => {
      const { data, error } = await getSupabaseClient()
        .from("user_roles")
        .select("role")
        .eq("user_id", auth.userId!);
      if (error) throw error;
      return (data ?? []).map((row) => row.role);
    },
    staleTime: 30_000,
  });

  const roleIsValid = rolesQuery.data?.includes(role) ?? false;
  const queryEnabled = Boolean(auth.userId && roleIsValid);

  const notificationsQuery = useQuery({
    queryKey: ["notifications", auth.userId, page],
    enabled: queryEnabled,
    refetchInterval: 30_000,
    queryFn: async () => {
      const from = page * PAGE_SIZE;
      const { data, count, error } = await getSupabaseClient()
        .from("notifications")
        .select("id, user_id, report_id, event_type, title, body, created_at, read_at", {
          count: "exact",
        })
        .eq("user_id", auth.userId!)
        .order("created_at", { ascending: false })
        .range(from, from + PAGE_SIZE - 1);
      if (error) throw error;
      return { rows: data ?? [], count: count ?? 0 };
    },
  });

  const unreadCountQuery = useQuery({
    queryKey: ["notification-unread-count", auth.userId],
    enabled: queryEnabled,
    refetchInterval: 30_000,
    queryFn: async () => {
      const { count, error } = await getSupabaseClient()
        .from("notifications")
        .select("id", { count: "exact", head: true })
        .eq("user_id", auth.userId!)
        .is("read_at", null);
      if (error) throw error;
      return count ?? 0;
    },
  });

  const preferencesQuery = useQuery({
    queryKey: ["notification-preferences", auth.userId],
    enabled: queryEnabled,
    queryFn: async () => {
      const { data, error } = await getSupabaseClient()
        .from("notification_preferences")
        .select("user_id, event_type, in_app_enabled, updated_at")
        .eq("user_id", auth.userId!);
      if (error) throw error;
      return data ?? [];
    },
    staleTime: 30_000,
  });

  useEffect(() => {
    if (!queryEnabled || !auth.userId) return;
    setLiveState("connecting");

    const channel = getSupabaseClient()
      .channel(`notifications:${auth.userId}`)
      .on(
        "postgres_changes",
        {
          event: "*",
          schema: "public",
          table: "notifications",
          filter: `user_id=eq.${auth.userId}`,
        },
        () => {
          void queryClient.invalidateQueries({
            queryKey: ["notifications", auth.userId],
          });
          void queryClient.invalidateQueries({
            queryKey: ["notification-unread-count", auth.userId],
          });
        },
      )
      .subscribe((status) => {
        setLiveState(status === "SUBSCRIBED" ? "connected" : "polling");
      });

    return () => {
      void getSupabaseClient().removeChannel(channel);
    };
  }, [auth.userId, queryClient, queryEnabled]);

  const preferences = useMemo(
    () =>
      new Map(
        (preferencesQuery.data ?? []).map((preference) => [
          preference.event_type,
          preference.in_app_enabled,
        ]),
      ),
    [preferencesQuery.data],
  );

  const preferenceMutation = useMutation({
    mutationFn: async ({
      eventType,
      enabled,
    }: {
      eventType: NotificationEventType;
      enabled: boolean;
    }) => {
      const { error } = await getSupabaseClient().from("notification_preferences").upsert(
        {
          user_id: auth.userId!,
          event_type: eventType,
          in_app_enabled: enabled,
          updated_at: new Date().toISOString(),
        },
        { onConflict: "user_id,event_type" },
      );
      if (error) throw error;
    },
    onSuccess: () =>
      queryClient.invalidateQueries({
        queryKey: ["notification-preferences", auth.userId],
      }),
    onError: (error) =>
      toast.error(error instanceof Error ? error.message : "Could not save your preference."),
  });

  const markReadMutation = useMutation({
    mutationFn: async (notificationId: string) => {
      const { error } = await getSupabaseClient()
        .from("notifications")
        .update({ read_at: new Date().toISOString() })
        .eq("id", notificationId)
        .eq("user_id", auth.userId!)
        .is("read_at", null);
      if (error) throw error;
    },
    onSuccess: () => invalidateNotificationQueries(queryClient, auth.userId),
  });

  const markAllReadMutation = useMutation({
    mutationFn: async () => {
      const { error } = await getSupabaseClient()
        .from("notifications")
        .update({ read_at: new Date().toISOString() })
        .eq("user_id", auth.userId!)
        .is("read_at", null);
      if (error) throw error;
    },
    onSuccess: () => invalidateNotificationQueries(queryClient, auth.userId),
    onError: (error) =>
      toast.error(error instanceof Error ? error.message : "Could not mark notifications as read."),
  });

  async function openNotification(notification: NotificationRow) {
    if (!notification.read_at) {
      try {
        await markReadMutation.mutateAsync(notification.id);
      } catch (error) {
        toast.error(
          error instanceof Error ? error.message : "Could not mark this notification as read.",
        );
        return;
      }
    }

    setPopoverOpen(false);
    const href = notificationReportHref(role, notification.report_id);
    if (href) window.location.assign(href);
  }

  if (!auth.loaded || !auth.userId) return null;
  if (rolesQuery.data && !roleIsValid) return null;

  const rows = notificationsQuery.data?.rows ?? [];
  const totalCount = notificationsQuery.data?.count ?? 0;
  const unreadCount = unreadCountQuery.data ?? 0;

  return (
    <Popover open={popoverOpen} onOpenChange={setPopoverOpen}>
      <PopoverTrigger asChild>
        <button
          type="button"
          className={cn(
            "relative rounded-md p-2 text-muted-foreground transition-colors hover:bg-muted hover:text-foreground",
            className,
          )}
          aria-label={`Notifications${unreadCount > 0 ? `, ${unreadCount} unread` : ""}`}
        >
          <Bell className="h-5 w-5" aria-hidden="true" />
          {unreadCount > 0 && (
            <span className="absolute -right-0.5 -top-0.5 flex h-4 min-w-4 items-center justify-center rounded-full bg-destructive px-1 text-[10px] font-semibold text-destructive-foreground">
              {unreadCount > 99 ? "99+" : unreadCount}
            </span>
          )}
        </button>
      </PopoverTrigger>
      <PopoverContent align="end" className="w-[min(22rem,calc(100vw-2rem))] p-0">
        <div className="flex items-center justify-between gap-3 border-b border-border px-4 py-3">
          <div>
            <p className="text-sm font-semibold">Notifications</p>
            <p className="text-xs text-muted-foreground">
              {unreadCount} unread ·{" "}
              {liveState === "connected"
                ? "Live updates connected"
                : liveState === "connecting"
                  ? "Connecting to live updates"
                  : "Polling fallback active"}
            </p>
          </div>
          <div className="flex items-center gap-1">
            <Button
              type="button"
              size="sm"
              variant="ghost"
              disabled={unreadCount === 0 || markAllReadMutation.isPending}
              onClick={() => markAllReadMutation.mutate()}
            >
              {markAllReadMutation.isPending ? (
                <Loader2 className="h-4 w-4 animate-spin" />
              ) : (
                <Check className="h-4 w-4" />
              )}
              <span className="sr-only sm:not-sr-only">Mark all read</span>
            </Button>
            <Button
              type="button"
              size="icon"
              variant="ghost"
              aria-label={
                preferencesOpen ? "Close notification preferences" : "Notification preferences"
              }
              onClick={() => setPreferencesOpen((open) => !open)}
            >
              <Settings className="h-4 w-4" />
            </Button>
          </div>
        </div>

        {auth.error && (
          <p role="alert" className="border-b border-border px-4 py-3 text-sm text-destructive">
            Could not check your sign-in session: {auth.error}
          </p>
        )}
        {rolesQuery.isError && (
          <QueryError
            message="Your notification permissions could not be checked."
            onRetry={() => void rolesQuery.refetch()}
          />
        )}
        {unreadCountQuery.isError && (
          <QueryError
            message="The unread notification count could not be loaded."
            onRetry={() => void unreadCountQuery.refetch()}
          />
        )}

        {preferencesOpen && (
          <div className="space-y-3 border-b border-border px-4 py-3">
            <p className="text-xs font-semibold">In-app notification preferences</p>
            {preferencesQuery.isError ? (
              <QueryError
                message="Notification preferences could not be loaded."
                onRetry={() => void preferencesQuery.refetch()}
              />
            ) : (
              NOTIFICATION_EVENTS_BY_ROLE[role].map((eventType) => (
                <label key={eventType} className="flex items-center justify-between gap-3 text-xs">
                  <span>{NOTIFICATION_EVENT_LABELS[eventType]}</span>
                  <Switch
                    checked={preferences.get(eventType) ?? true}
                    disabled={preferencesQuery.isLoading || preferenceMutation.isPending}
                    onCheckedChange={(enabled) => preferenceMutation.mutate({ eventType, enabled })}
                    aria-label={`Enable ${NOTIFICATION_EVENT_LABELS[eventType]} notifications`}
                  />
                </label>
              ))
            )}
          </div>
        )}

        {notificationsQuery.isError ? (
          <QueryError
            message="Notifications could not be loaded."
            onRetry={() => void notificationsQuery.refetch()}
          />
        ) : notificationsQuery.isLoading ? (
          <div
            role="status"
            className="flex items-center justify-center gap-2 px-4 py-8 text-sm text-muted-foreground"
          >
            <Loader2 className="h-4 w-4 animate-spin" /> Loading notifications…
          </div>
        ) : rows.length === 0 ? (
          <p className="px-4 py-8 text-center text-sm text-muted-foreground">
            {page === 0 ? "You're all caught up." : "No older notifications."}
          </p>
        ) : (
          <ul className="max-h-80 divide-y divide-border overflow-y-auto">
            {rows.map((notification) => (
              <li key={notification.id}>
                <button
                  type="button"
                  onClick={() => void openNotification(notification)}
                  disabled={markReadMutation.isPending}
                  className={cn(
                    "flex w-full gap-3 px-4 py-3 text-left transition-colors hover:bg-muted/60 disabled:opacity-70",
                    !notification.read_at && "bg-primary/5",
                  )}
                >
                  <span
                    className={cn(
                      "mt-1.5 h-2 w-2 shrink-0 rounded-full",
                      notification.read_at ? "bg-transparent" : "bg-primary",
                    )}
                    aria-hidden="true"
                  />
                  <span className="min-w-0 flex-1">
                    <span className="block text-sm font-medium">{notification.title}</span>
                    <span className="mt-0.5 block text-xs text-muted-foreground">
                      {notification.body}
                    </span>
                    <time
                      className="mt-1 block text-[11px] text-muted-foreground"
                      dateTime={notification.created_at}
                    >
                      {formatNotificationTime(notification.created_at)}
                    </time>
                  </span>
                </button>
              </li>
            ))}
          </ul>
        )}

        <div className="flex items-center justify-between border-t border-border px-3 py-2">
          <Button
            type="button"
            size="sm"
            variant="ghost"
            disabled={page === 0 || notificationsQuery.isFetching}
            onClick={() => setPage((current) => Math.max(0, current - 1))}
          >
            <ChevronLeft className="h-4 w-4" /> Newer
          </Button>
          <span className="text-[11px] text-muted-foreground">
            {totalCount === 0
              ? "History"
              : `Page ${page + 1} of ${Math.ceil(totalCount / PAGE_SIZE)}`}
          </span>
          <Button
            type="button"
            size="sm"
            variant="ghost"
            disabled={(page + 1) * PAGE_SIZE >= totalCount || notificationsQuery.isFetching}
            onClick={() => setPage((current) => current + 1)}
          >
            Older <ChevronRight className="h-4 w-4" />
          </Button>
        </div>
      </PopoverContent>
    </Popover>
  );
}

function QueryError({ message, onRetry }: { message: string; onRetry: () => void }) {
  return (
    <div
      role="alert"
      className="flex items-center justify-between gap-2 px-4 py-3 text-xs text-destructive"
    >
      <span>{message}</span>
      <Button type="button" size="sm" variant="outline" onClick={onRetry}>
        Retry
      </Button>
    </div>
  );
}

function invalidateNotificationQueries(
  queryClient: ReturnType<typeof useQueryClient>,
  userId: string | null,
) {
  void queryClient.invalidateQueries({ queryKey: ["notifications", userId] });
  void queryClient.invalidateQueries({ queryKey: ["notification-unread-count", userId] });
}

function formatNotificationTime(value: string) {
  return new Intl.DateTimeFormat("en-ZA", {
    dateStyle: "medium",
    timeStyle: "short",
  }).format(new Date(value));
}
