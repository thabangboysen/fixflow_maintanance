# Phase 5 management workflow guard regression plan

## Safety requirements

- Run only against a disposable, isolated Supabase test project after migration
  `0004` and before any production deployment.
- Use synthetic Auth users, student/staff directory rows, reports, and
  `example.invalid` email addresses. Do not copy production records.
- Exercise user operations with each test user's authenticated access token.
  Do not substitute a service-role token for role-bound assertions.
- Do not run these tests against production. The migration and this plan have
  not been executed against any database.

## Preconditions

1. Confirm the test project's reference and URL independently.
2. Confirm migrations `0000` through `0004` are applied and migration `0005`
   has not already been applied.
3. Apply migration `0005` only to this isolated project through the established
   Drizzle migration runner, then confirm the recorded migration version and
   installed guard function before creating fixtures.
4. Create isolated fixtures for:
   - one active management user;
   - one active administrator;
   - two active maintenance staff users, one inactive staff user, and one
     non-staff office user;
   - one student user;
   - reports in `Submitted`, `Acknowledged`, `Assigned`, `In Progress`,
     `Completed`, and `Closed` states, with assignments arranged for the
     worker-access checks below.
5. Capture fixture IDs and initial report fields so each attempted write can
   be compared with the persisted state.

## Regression cases

| Case                             | Authenticated operation                                                                                                                                  | Expected result                                                                                                                                 |
| -------------------------------- | -------------------------------------------------------------------------------------------------------------------------------------------------------- | ----------------------------------------------------------------------------------------------------------------------------------------------- |
| Management direct workflow write | Directly update `status`, `priority`, or `assigned_staff_id` on an office-visible report without calling an RPC                                          | Rejected; persisted values remain unchanged.                                                                                                    |
| Valid management assignment      | Call `management_assign_report` for an acknowledged report and active staff whose skill matches the report                                               | Succeeds; report is assigned and transitions to `Assigned`.                                                                                     |
| Invalid status transitions       | Attempt assignment before acknowledgement; verify/reopen a report in an invalid state; attempt other transitions outside the RPC's allowed lifecycle     | Rejected; persisted report state remains unchanged.                                                                                             |
| Invalid assignee                 | Call assignment RPC with inactive staff, a non-staff office account, or active staff whose skill does not match                                          | Rejected; assignment remains unchanged.                                                                                                         |
| Staff isolation                  | Directly update a report assigned to the other worker, and call the staff update RPC for that report                                                     | No direct row is changed; RPC rejects the unassigned report.                                                                                    |
| Student restrictions             | Directly update status/assignment on the student's own report and call a management RPC                                                                  | Rejected; status and assignment remain unchanged.                                                                                               |
| Administrator role behavior      | Call a valid management workflow RPC as admin; attempt a direct workflow update without RPC context; compare directory write behavior against management | Valid RPC follows existing admin-as-management behavior; direct workflow write is rejected; only admin can perform admin-only directory writes. |

## Completion criteria

- Every expected rejection is verified from the API response and unchanged
  persisted values.
- Every expected success is verified from the resulting report row/history.
- Fixtures are removed by discarding the isolated test project or through its
  controlled test cleanup procedure.
- Record the project reference, migration version, test date, and results
  without recording credentials or personal data.

## Phase 5 rollback strategy

Migration `0005` changes a function body only; it adds no schema objects,
policies, grants, or triggers. If deployment must be reversed after a
successful application, keep the null-safe guard in place and roll back
application releases independently. If the guard requires further changes,
deploy a reviewed forward migration. Do not restore the pre-0005 fail-open
function body. For isolated tests, discarding the test project is the safest
cleanup path; no rollback SQL is provided or executed.

## Current test-environment limitation

The repository's Vitest setup is browser/jsdom-only and contains no PostgreSQL
or Supabase integration harness. No `SUPABASE_DB_MIGRATION_URL`,
`DATABASE_URL`, or `TEST_DATABASE_URL` is configured in this workspace.
Consequently, these database authorization cases are a plan only; they are not
implemented as executable tests or claimed as passed.
The Phase 6 Vitest test checks the forward migration's source contract only; it
does not execute SQL or prove installed-database behavior.

## Phase 6 forward-hardening addendum

The forward-only migration `0006_phase6_management_workflow_guard_hardening`
removes the report guard's reliance on caller-settable custom settings and
revokes authenticated update privileges on workflow columns. Only the
authenticated `photo_path` update grant remains for the student photo flow.
Management and staff workflow changes continue through their checked RPCs.

For an isolated disposable test project, apply migrations `0000` through
`0006`, then verify:

| Case                          | Authenticated operation                                                                        | Expected result                                                                                                                             |
| ----------------------------- | ---------------------------------------------------------------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------- |
| Forged old management setting | Set `fixflow.management_report_update` and directly update a workflow column                   | The direct update is denied by column privileges; report state is unchanged.                                                                |
| Forged old staff setting      | Set `fixflow.assigned_report_update` and directly update a workflow column                     | The direct update is denied by column privileges; report state is unchanged.                                                                |
| Student workflow write        | Directly change status, priority, assignment, or completion fields on the student's own report | Denied; only the valid one-time `photo_path` update remains available.                                                                      |
| Management/admin RPCs         | Acknowledge, assign, change priority, verify, or reject/reopen through the existing RPCs       | Valid operations succeed; invalid state transitions and invalid assignees are rejected.                                                     |
| Staff RPCs                    | Acknowledge and update a report assigned to the authenticated worker                           | Valid transitions succeed; another worker's report is rejected.                                                                             |
| Privilege and guard metadata  | Run `drizzle/validation/phase6_management_workflow_guard_assertions.sql`                       | Authenticated has no workflow-column UPDATE privileges but retains `photo_path`; the guard and RPCs do not rely on the old custom settings. |

These are execution instructions for a later isolated test run. They were not
run against the existing local database as part of the read-only review and
must not be run against production.
Migration `0006` is forward-only; any follow-up correction should use another
reviewed migration rather than restoring the caller-settable authorization
path.
