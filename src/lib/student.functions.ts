import { createServerFn } from "@tanstack/react-start";
import type { SupabaseClient } from "@supabase/supabase-js";
import { z } from "zod";
import { requireSupabaseAuth } from "@/integrations/supabase/auth-middleware";
import type { Database } from "@/integrations/supabase/types";
import { assertStudentAccess, assertStudentReportOwnership, type AppRole } from "./access-control";
import { studentNumberSchema } from "./student-number";
import { resolveStudentImportContact } from "./student-import";

type ProblemCategory = Database["public"]["Enums"]["problem_category"];

const CATEGORIES: ProblemCategory[] = [
  "Electrical",
  "Plumbing",
  "Broken/Damaged",
  "Cleaning",
  "Safety/Security",
  "Other",
];

const reportingNumberSchema = studentNumberSchema;

type StudentClientContext = {
  userId: string;
  supabase: SupabaseClient<Database>;
};

async function findAuthenticatedStudent(context: StudentClientContext) {
  const { data: roleRows, error: roleError } = await context.supabase
    .from("user_roles")
    .select("role")
    .eq("user_id", context.userId);
  if (roleError) throw new Error("Could not verify your account permissions.");

  const { data: student, error } = await context.supabase
    .from("students")
    .select(
      "id, full_name, student_number, email, residence, active, user_id, room_id, rooms(room_name, units(unit_number, blocks(block_name)))",
    )
    .eq("user_id", context.userId)
    .maybeSingle();
  if (error) throw new Error("Could not verify your student account.");

  return assertStudentAccess(
    context.userId,
    (roleRows ?? []).map((row: { role: AppRole }) => row.role),
    student,
  );
}

function shapeStudent(student: {
  full_name: string;
  student_number: string;
  residence: string;
  rooms: {
    room_name: string;
    units: { unit_number: string; blocks: { block_name: string } | null } | null;
  } | null;
}) {
  const room = student.rooms;
  const unit = room?.units ?? null;
  const block = unit?.blocks ?? null;
  return {
    fullName: student.full_name,
    studentNumber: student.student_number,
    residence: student.residence,
    block: block?.block_name ?? null,
    unit: unit?.unit_number ?? null,
    room: room?.room_name ?? null,
    roomLabel:
      block && unit && room ? `${block.block_name}${unit.unit_number}${room.room_name}` : null,
  };
}

// "A101A" -> block "A", unit "101", room "A"
function parseRoomLabel(label: string | null, block: string | null) {
  const fallbackBlock = (block ?? "").trim().toUpperCase() || null;
  const trimmed = (label ?? "").trim().toUpperCase();
  if (!trimmed) return { block: fallbackBlock, unit: null, room: null };
  const match = /^([A-Z])\s*(\d+)\s*([A-Z]*)$/.exec(trimmed);
  if (!match) return { block: fallbackBlock, unit: null, room: trimmed };
  const letter = match[1] ?? "";
  const unit = match[2] ?? "";
  const room = match[3] ?? "";
  return { block: fallbackBlock ?? letter, unit, room: room || null };
}

/* ---------------- Report submission ---------------- */

export const submitStudentReportSchema = z.object({
  category: z.enum(CATEGORIES as [ProblemCategory, ...ProblemCategory[]]),
  description: z
    .string()
    .trim()
    .min(10, "Please describe the problem in a little more detail.")
    .max(2000),
});

export const submitStudentReport = createServerFn({ method: "POST" })
  .middleware([requireSupabaseAuth])
  .inputValidator((data) => submitStudentReportSchema.parse(data))
  .handler(async ({ data, context }) => {
    const student = await findAuthenticatedStudent(context);
    const s = shapeStudent(student);
    if (!s.block || !s.unit || !s.room) {
      throw new Error(
        "Your room has not been allocated yet, so we can't log a report. Please contact Corridor Hills Management.",
      );
    }
    const { data: inserted, error } = await context.supabase
      .from("maintenance_reports")
      .insert({
        student_id: student.id,
        category: data.category,
        description: data.description,
      })
      .select("id, report_reference")
      .single();
    if (error) throw new Error(error.message);
    return { reportId: inserted.id, reference: inserted.report_reference, ...s };
  });

// Attaches the photo the student uploaded for their new report.
export const setReportPhoto = createServerFn({ method: "POST" })
  .middleware([requireSupabaseAuth])
  .inputValidator((data) =>
    z.object({ reportId: z.string().uuid(), path: z.string().trim().min(1).max(500) }).parse(data),
  )
  .handler(async ({ data, context }) => {
    const student = await findAuthenticatedStudent(context);
    const expectedPhotoPath = new RegExp(
      `^${context.userId}/${data.reportId}\\.(jpe?g|png|webp)$`,
      "i",
    );
    if (!expectedPhotoPath.test(data.path)) {
      throw new Error("The photo path is not valid for this report.");
    }
    const { data: report, error: reportError } = await context.supabase
      .from("maintenance_reports")
      .select("id, student_id")
      .eq("id", data.reportId)
      .eq("student_id", student.id)
      .maybeSingle();
    if (reportError) throw new Error("Could not verify report ownership.");
    if (!report) throw new Error("You can only attach a photo to your own report.");
    assertStudentReportOwnership(student.id, report.student_id);
    const { sanitizeUploadedReportPhoto } = await import("./report-photo.server");
    await sanitizeUploadedReportPhoto(data.path);
    const { error } = await context.supabase
      .from("maintenance_reports")
      .update({ photo_path: data.path })
      .eq("id", data.reportId)
      .eq("student_id", student.id);
    if (error) throw new Error(error.message);
    return { ok: true };
  });

/* ---------------- Tracking ---------------- */

export const trackStudentReports = createServerFn({ method: "POST" })
  .middleware([requireSupabaseAuth])
  .handler(async ({ context }) => {
    const student = await findAuthenticatedStudent(context);
    const { data: reports, error } = await context.supabase
      .from("maintenance_reports")
      .select(
        "id, report_reference, category, description, status, priority, created_at, completed_at, verified_at, photo_path, block_name, unit_number, room_name",
      )
      .eq("student_id", student.id)
      .order("created_at", { ascending: false });
    if (error) throw new Error(error.message);

    const reportIds = (reports ?? []).map((report) => report.id);
    const updatesByReport = new Map<
      string,
      {
        id: string;
        action: string;
        previousStatus: string | null;
        newStatus: string | null;
        createdAt: string;
      }[]
    >();
    if (reportIds.length > 0) {
      const { data: updates, error: updatesError } = await context.supabase
        .from("report_history")
        .select("id, report_id, action, previous_status, new_status, created_at")
        .in("report_id", reportIds)
        .order("created_at", { ascending: false });
      if (updatesError) throw new Error("Could not load report updates.");

      for (const update of updates ?? []) {
        const reportUpdates = updatesByReport.get(update.report_id) ?? [];
        reportUpdates.push({
          id: update.id,
          action: update.action,
          previousStatus: update.previous_status,
          newStatus: update.new_status,
          createdAt: update.created_at,
        });
        updatesByReport.set(update.report_id, reportUpdates);
      }
    }

    const shaped = await Promise.all(
      (reports ?? []).map(async (r) => {
        let photoUrl: string | null = null;
        if (r.photo_path) {
          const { data: signed, error: photoError } = await context.supabase.storage
            .from("report-photos")
            .createSignedUrl(r.photo_path, 60 * 30);
          if (photoError) throw new Error("Could not load a report photo.");
          photoUrl = signed?.signedUrl ?? null;
        }
        return {
          id: r.id,
          reference: r.report_reference,
          category: r.category,
          description: r.description,
          status: r.status,
          priority: r.priority,
          createdAt: r.created_at,
          completedAt: r.completed_at,
          verifiedAt: r.verified_at,
          photoUrl,
          roomLabel: `${r.block_name}${r.unit_number}${r.room_name}`,
          updates: updatesByReport.get(r.id) ?? [],
        };
      }),
    );
    return { student: shapeStudent(student), reports: shaped };
  });

/* ---------------- Admin CSV import ---------------- */

const csvRowSchema = z.object({
  studentNumber: reportingNumberSchema,
  fullName: z.string().trim().min(2, "Full name is required.").max(120),
  email: z.preprocess(
    (value) => (typeof value === "string" && value.trim() === "" ? undefined : value),
    z.string().trim().email("Enter a valid student email address.").max(254).optional(),
  ),
  phone: z.preprocess(
    (value) => (typeof value === "string" && value.trim() === "" ? undefined : value),
    z.string().trim().max(30, "Phone numbers must be 30 characters or fewer.").optional(),
  ),
  residence: z.preprocess(
    (value) => (typeof value === "string" && value.trim() === "" ? undefined : value),
    z.string().trim().min(1).max(120).optional(),
  ),
  roomNumber: z.string().trim().max(30).optional().default(""),
  block: z.string().trim().max(10).optional().default(""),
});

export const importStudents = createServerFn({ method: "POST" })
  .middleware([requireSupabaseAuth])
  .inputValidator((data) =>
    z
      .object({
        rows: z
          .array(csvRowSchema)
          .min(1, "The file has no student rows.")
          .max(1000, "Import at most 1000 students per file.")
          .superRefine((rows, ctx) => {
            const seen = new Set<string>();
            const seenEmails = new Set<string>();
            for (const [index, row] of rows.entries()) {
              if (seen.has(row.studentNumber)) {
                ctx.addIssue({
                  code: "custom",
                  path: [index, "studentNumber"],
                  message: "Student numbers must be unique in the import file.",
                });
              }
              seen.add(row.studentNumber);
              const normalizedEmail = row.email?.toLowerCase();
              if (normalizedEmail && seenEmails.has(normalizedEmail)) {
                ctx.addIssue({
                  code: "custom",
                  path: [index, "email"],
                  message: "Student email addresses must be unique in the import file.",
                });
              }
              if (normalizedEmail) seenEmails.add(normalizedEmail);
            }
          }),
      })
      .parse(data),
  )
  .handler(async ({ data, context }) => {
    const { data: isAdmin } = await context.supabase.rpc("has_role", {
      _user_id: context.userId,
      _role: "admin",
    });
    if (!isAdmin) throw new Error("Only administrators can import students.");

    const { supabaseAdmin } = await import("@/integrations/supabase/client.server");

    // Resolve room labels ("A101A") to the residence structure in one pass.
    const [blocksRes, unitsRes, roomsRes] = await Promise.all([
      supabaseAdmin.from("blocks").select("id, block_name"),
      supabaseAdmin.from("units").select("id, unit_number, block_id"),
      supabaseAdmin.from("rooms").select("id, room_name, unit_id"),
    ]);
    if (blocksRes.error || unitsRes.error || roomsRes.error) {
      throw new Error("Could not load the residence structure for this import.");
    }
    const blockById = new Map(
      (blocksRes.data ?? []).map((b) => [b.id, b.block_name.toUpperCase()]),
    );
    const unitById = new Map((unitsRes.data ?? []).map((u) => [u.id, u]));
    const roomKeyToId = new Map<string, string>();
    for (const room of roomsRes.data ?? []) {
      const unit = unitById.get(room.unit_id);
      const block = unit ? blockById.get(unit.block_id) : null;
      if (unit && block) {
        roomKeyToId.set(`${block}|${unit.unit_number}|${room.room_name.toUpperCase()}`, room.id);
      }
    }

    const numbers = data.rows.map((r) => r.studentNumber);
    const { data: studentsExisting, error: studentsError } = await supabaseAdmin
      .from("students")
      .select("id, student_number, email, phone, user_id, room_id, residence")
      .in("student_number", numbers);
    if (studentsError) throw new Error("Could not check the existing student directory.");
    const studentsByNumber = new Map(
      (studentsExisting ?? []).map((student) => [student.student_number, student]),
    );

    const importEmails = data.rows
      .map((row) => row.email?.trim().toLowerCase())
      .filter((email): email is string => !!email);
    const emailOwnerByNormalizedEmail = new Map<
      string,
      { id: string; student_number: string; email: string }
    >();
    if (importEmails.length > 0) {
      const { data: emailMatches, error: emailError } = await supabaseAdmin
        .from("students")
        .select("id, student_number, email")
        .in("email", importEmails);
      if (emailError) throw new Error("Could not verify student email uniqueness.");
      for (const student of emailMatches ?? []) {
        emailOwnerByNormalizedEmail.set(student.email.trim().toLowerCase(), student);
      }
    }
    for (const row of data.rows) {
      const current = studentsByNumber.get(row.studentNumber);
      const contact = resolveStudentImportContact(current ?? null, row);
      const emailOwner = emailOwnerByNormalizedEmail.get(contact.email.toLowerCase());
      if (emailOwner && emailOwner.student_number !== row.studentNumber) {
        throw new Error(`The email address ${contact.email} belongs to another student.`);
      }
      const parsed = parseRoomLabel(row.roomNumber || null, row.block || null);
      const roomId =
        parsed.block && parsed.unit && parsed.room
          ? (roomKeyToId.get(`${parsed.block}|${parsed.unit}|${parsed.room}`) ?? null)
          : null;
      if ((row.roomNumber || row.block) && !roomId) {
        throw new Error(
          `Could not match room ${row.roomNumber || row.block} for student ${row.studentNumber}.`,
        );
      }
    }

    let created = 0;
    let updated = 0;
    for (const row of data.rows) {
      const parsed = parseRoomLabel(row.roomNumber || null, row.block || null);
      const roomId =
        parsed.block && parsed.unit && parsed.room
          ? (roomKeyToId.get(`${parsed.block}|${parsed.unit}|${parsed.room}`) ?? null)
          : null;

      const current = studentsByNumber.get(row.studentNumber);
      if ((row.roomNumber || row.block) && !roomId) {
        throw new Error(
          `Could not match room ${row.roomNumber || row.block} for student ${row.studentNumber}.`,
        );
      }
      const contact = resolveStudentImportContact(current ?? null, row);
      const studentValues = {
        full_name: row.fullName,
        residence: row.residence ?? current?.residence ?? "Corridor Hill",
        room_id: roomId ?? current?.room_id ?? null,
        email: contact.email,
        phone: contact.phone,
      };
      if (current) {
        const { error } = await supabaseAdmin
          .from("students")
          .update(studentValues)
          .eq("id", current.id);
        if (error) throw new Error(`Could not update student ${row.studentNumber}.`);
        updated += 1;
      } else {
        const { error } = await supabaseAdmin.from("students").insert({
          ...studentValues,
          student_number: row.studentNumber,
        });
        if (error) throw new Error(`Could not add student ${row.studentNumber}.`);
        created += 1;
      }
    }

    return { created, updated };
  });
