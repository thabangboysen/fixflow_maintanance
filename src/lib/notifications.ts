import type {
  Database,
  NotificationEventType as DatabaseNotificationEventType,
} from "@/integrations/supabase/types";

export type NotificationRole = Database["public"]["Enums"]["app_role"];

export const NOTIFICATION_EVENT_TYPES = [
  "report_submitted",
  "report_acknowledged",
  "work_assigned",
  "work_reassigned",
  "work_started",
  "progress_updated",
  "completion_submitted",
  "completion_verified",
  "work_reopened",
] as const satisfies readonly DatabaseNotificationEventType[];

export type NotificationEventType = (typeof NOTIFICATION_EVENT_TYPES)[number];

export const NOTIFICATION_EVENT_LABELS: Record<NotificationEventType, string> = {
  report_submitted: "New reports",
  report_acknowledged: "Report acknowledgements",
  work_assigned: "Work assigned to me",
  work_reassigned: "Assignment changes",
  work_started: "Work started",
  progress_updated: "Progress updates",
  completion_submitted: "Work submitted for review",
  completion_verified: "Work verified",
  work_reopened: "Work reopened",
};

export const NOTIFICATION_EVENTS_BY_ROLE: Record<
  NotificationRole,
  readonly NotificationEventType[]
> = {
  student: [
    "report_acknowledged",
    "work_started",
    "progress_updated",
    "completion_submitted",
    "completion_verified",
  ],
  staff: ["work_assigned", "work_reassigned", "completion_verified", "work_reopened"],
  management: ["report_submitted", "work_started", "completion_submitted", "work_reopened"],
  admin: ["report_submitted", "work_started", "completion_submitted", "work_reopened"],
};

export function notificationReportHref(
  role: NotificationRole,
  reportId: string | null,
): string | null {
  if (!reportId) return null;

  const encodedId = encodeURIComponent(reportId);
  if (role === "student") return `/track?reportId=${encodedId}`;
  if (role === "staff") return `/staff?reportId=${encodedId}`;
  return `/management?view=reports&reportId=${encodedId}`;
}
