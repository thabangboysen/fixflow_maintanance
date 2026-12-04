import type { Database } from "@/integrations/supabase/types";

type Status = Database["public"]["Enums"]["report_status"];

export function canWorkerAcknowledge(status: Status, acknowledgedAt: string | null) {
  return status === "Assigned" && acknowledgedAt === null;
}

export function canWorkerStart(status: Status, acknowledgedAt: string | null) {
  return status === "Assigned" && acknowledgedAt !== null;
}

export function canWorkerSubmit(status: Status) {
  return status === "In Progress";
}

export function canManagementAcknowledge(status: Status) {
  return status === "Submitted";
}

export function canManagementVerify(status: Status) {
  return status === "Completed";
}

export function canManagementReopen(status: Status) {
  return status === "Completed" || status === "Closed";
}
