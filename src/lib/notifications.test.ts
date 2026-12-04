import { describe, expect, it } from "vitest";
import {
  NOTIFICATION_EVENTS_BY_ROLE,
  NOTIFICATION_EVENT_TYPES,
  notificationReportHref,
} from "./notifications";

describe("notification routing", () => {
  it("covers the notification event types in the database contract", () => {
    expect(NOTIFICATION_EVENT_TYPES).toHaveLength(9);
    expect(new Set(NOTIFICATION_EVENT_TYPES).size).toBe(NOTIFICATION_EVENT_TYPES.length);
    expect(NOTIFICATION_EVENTS_BY_ROLE.student).toContain("progress_updated");
    expect(NOTIFICATION_EVENTS_BY_ROLE.staff).toContain("work_assigned");
    expect(NOTIFICATION_EVENTS_BY_ROLE.management).toContain("report_submitted");
    expect(NOTIFICATION_EVENTS_BY_ROLE.admin).toContain("completion_submitted");
    expect(new Set(Object.values(NOTIFICATION_EVENTS_BY_ROLE).flat())).toEqual(
      new Set(NOTIFICATION_EVENT_TYPES),
    );
  });

  it("routes each role to the report view they are allowed to use", () => {
    const reportId = "9bd2f79c-12b6-44d0-9260-e3fe6cba1244";

    expect(notificationReportHref("student", reportId)).toBe(`/track?reportId=${reportId}`);
    expect(notificationReportHref("staff", reportId)).toBe(`/staff?reportId=${reportId}`);
    expect(notificationReportHref("management", reportId)).toBe(
      `/management?view=reports&reportId=${reportId}`,
    );
    expect(notificationReportHref("admin", reportId)).toBe(
      `/management?view=reports&reportId=${reportId}`,
    );
    expect(notificationReportHref("student", null)).toBeNull();
    expect(notificationReportHref("staff", "//example.invalid")).toBe(
      "/staff?reportId=%2F%2Fexample.invalid",
    );
  });
});
