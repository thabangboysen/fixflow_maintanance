import { describe, expect, it } from "vitest";
import {
  canManagementAcknowledge,
  canManagementReopen,
  canManagementVerify,
  canWorkerAcknowledge,
  canWorkerStart,
  canWorkerSubmit,
} from "./maintenance-workflow";

describe("maintenance workflow actions", () => {
  it("requires an assigned job to be acknowledged before work starts", () => {
    expect(canWorkerAcknowledge("Assigned", null)).toBe(true);
    expect(canWorkerStart("Assigned", null)).toBe(false);
    expect(canWorkerStart("Assigned", "2026-01-01T10:00:00Z")).toBe(true);
    expect(canWorkerAcknowledge("In Progress", null)).toBe(false);
  });

  it("allows workers to submit completion only after starting work", () => {
    expect(canWorkerSubmit("Assigned")).toBe(false);
    expect(canWorkerSubmit("In Progress")).toBe(true);
    expect(canWorkerSubmit("Completed")).toBe(false);
  });

  it("requires management acknowledgement before assignment and verification before closure", () => {
    expect(canManagementAcknowledge("Submitted")).toBe(true);
    expect(canManagementAcknowledge("Acknowledged")).toBe(false);
    expect(canManagementVerify("Completed")).toBe(true);
    expect(canManagementVerify("In Progress")).toBe(false);
    expect(canManagementReopen("Completed")).toBe(true);
    expect(canManagementReopen("Closed")).toBe(true);
    expect(canManagementReopen("Assigned")).toBe(false);
  });
});
