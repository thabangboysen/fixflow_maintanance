import { createHmac, randomBytes, randomUUID } from "node:crypto";
import { isIP } from "node:net";
import { createFileRoute } from "@tanstack/react-router";
import { getAppOrigin } from "@/integrations/supabase/server-config";
import { validateReportPhoto } from "@/lib/report-photo.server";
import { publicStudentReportClaimSchema } from "@/lib/public-student-report";

const categories = [
  "Electrical",
  "Plumbing",
  "Broken/Damaged",
  "Cleaning",
  "Safety/Security",
  "Other",
] as const;

class RequestBodyTooLargeError extends Error {}

async function readLimitedRequest(request: Request) {
  const reader = request.body?.getReader();
  if (!reader) throw new Error("Request body is unavailable.");

  const chunks: Uint8Array[] = [];
  let total = 0;
  while (true) {
    const { done, value } = await reader.read();
    if (done) break;
    total += value.byteLength;
    if (total > 9 * 1024 * 1024) {
      await reader.cancel();
      throw new RequestBodyTooLargeError();
    }
    chunks.push(value);
  }

  const bytes = new Uint8Array(total);
  let offset = 0;
  for (const chunk of chunks) {
    bytes.set(chunk, offset);
    offset += chunk.byteLength;
  }
  const headers = new Headers(request.headers);
  headers.delete("content-length");
  return new Request(request.url, { method: request.method, headers, body: bytes });
}

function isSameOriginRequest(request: Request) {
  const appOrigin = getAppOrigin();
  const origin = request.headers.get("origin");
  if (!origin) return false;
  try {
    return new URL(origin).origin === appOrigin;
  } catch {
    return false;
  }
}

function jsonResponse(body: unknown, status: number) {
  return Response.json(body, {
    status,
    headers: {
      "Cache-Control": "no-store, private",
      "Content-Type": "application/json; charset=utf-8",
      "X-Content-Type-Options": "nosniff",
    },
  });
}

function clientAddress(request: Request) {
  if (process.env["VERCEL"] === "1") {
    // Vercel supplies x-real-ip; never prefer caller-controlled forwarding headers.
    const vercelClientAddress = request.headers.get("x-real-ip")?.trim();
    return vercelClientAddress && isIP(vercelClientAddress) ? vercelClientAddress : null;
  }
  if (process.env["NODE_ENV"] !== "production") return "local-development";
  return null;
}

function fingerprint(scope: string, value: string) {
  const key = process.env["SUPABASE_SERVICE_ROLE_KEY"];
  if (!key)
    throw new Error("Missing required server environment variable: SUPABASE_SERVICE_ROLE_KEY.");
  return createHmac("sha256", key).update(`${scope}:${value}`).digest("hex");
}

async function reserveSubmission(
  request: Request,
  rateLimitKey: string,
  intent: "submit" | "track",
) {
  const address = clientAddress(request);
  if (!address) throw new Error("A trusted client IP header is required for student reporting.");

  const { supabaseAdmin } = await import("@/integrations/supabase/client.server");
  const { data, error } = await supabaseAdmin.rpc("claim_student_report_submission", {
    _intent: intent,
    _ip_fingerprint: fingerprint("ip", address),
    _student_fingerprint: fingerprint(intent === "submit" ? "student" : "reference", rateLimitKey),
  });
  if (error) {
    console.error("[Student report] Rate-limit RPC error:", {
      code: error.code,
      message: error.message,
      details: error.details,
      hint: error.hint,
    });

    throw new Error("Could not verify the student reporting rate limit.");
  }
  if (!data) return false;
  return true;
}

function createPublicReportReference() {
  const year = String(new Date().getUTCFullYear()).padStart(4, "0");
  return `CH-${year}-${randomBytes(32).toString("hex").toUpperCase()}`;
}

function cleanDescription(value: string) {
  let printable = "";
  for (const character of value.normalize("NFKC").replace(/\r\n?/g, "\n")) {
    const codePoint = character.codePointAt(0);
    printable +=
      codePoint !== undefined &&
      ((codePoint < 0x20 && codePoint !== 0x09 && codePoint !== 0x0a) ||
        (codePoint >= 0x7f && codePoint <= 0x9f))
        ? ""
        : character;
  }
  return printable.trim();
}

async function handleReportRequest(request: Request) {
  try {
    if (!isSameOriginRequest(request)) {
      return jsonResponse({ error: "Request not allowed." }, 403);
    }

    let boundedRequest: Request;
    try {
      boundedRequest = await readLimitedRequest(request);
    } catch (error) {
      if (error instanceof RequestBodyTooLargeError) {
        return jsonResponse({ error: "Choose a photo under 8 MB." }, 413);
      }
      throw error;
    }

    const contentType = boundedRequest.headers.get("content-type")?.toLowerCase() ?? "";
    if (contentType.includes("application/json")) {
      let body: unknown;
      try {
        body = await boundedRequest.json();
      } catch {
        return jsonResponse({ error: "Invalid request." }, 400);
      }
      if (
        !body ||
        typeof body !== "object" ||
        !("intent" in body) ||
        body.intent !== "track" ||
        !("reference" in body) ||
        typeof body.reference !== "string"
      ) {
        return jsonResponse({ error: "Invalid request." }, 400);
      }

      const reference = body.reference.trim().toUpperCase();
      if (!/^CH-\d{4}-[A-F0-9]{64}$/.test(reference)) {
        return jsonResponse({ error: "Enter a valid report reference." }, 400);
      }
      if (!(await reserveSubmission(request, reference, "track"))) {
        return jsonResponse({ error: "Too many attempts. Please try again later." }, 429);
      }

      const { supabaseAdmin } = await import("@/integrations/supabase/client.server");
      const { data: report, error } = await supabaseAdmin
        .from("maintenance_reports")
        .select("report_reference, category, status, created_at, updated_at")
        .eq("report_reference", reference)
        .eq("student_identity_verified", false)
        .maybeSingle();
      if (error) throw new Error("Could not look up the report reference.");
      if (!report) return jsonResponse({ error: "No report was found for that reference." }, 404);

      return jsonResponse(
        {
          report: {
            reference: report.report_reference,
            category: report.category,
            status: report.status,
            createdAt: report.created_at,
            updatedAt: report.updated_at,
          },
        },
        200,
      );
    }

    if (!contentType.includes("multipart/form-data")) {
      return jsonResponse({ error: "Unsupported request format." }, 415);
    }

    let form: FormData;
    try {
      form = await boundedRequest.formData();
    } catch {
      return jsonResponse({ error: "Invalid report form." }, 400);
    }

    if (form.get("intent") !== "submit") {
      return jsonResponse({ error: "Invalid request." }, 400);
    }

    const claimValues = {
      studentNumber: form.get("studentNumber"),
      roomNumber: form.get("roomNumber"),
      firstName: form.get("firstName"),
      surname: form.get("surname"),
    };
    if (Object.values(claimValues).some((value) => typeof value !== "string")) {
      return jsonResponse({ error: "Complete all student and room details." }, 400);
    }
    const parsedClaim = publicStudentReportClaimSchema.safeParse(claimValues);
    if (!parsedClaim.success) {
      return jsonResponse(
        { error: parsedClaim.error.issues[0]?.message ?? "Complete all student and room details." },
        400,
      );
    }

    const submittedCategory = form.get("category");
    const submittedDescription = form.get("description");
    const validCategory =
      typeof submittedCategory === "string"
        ? categories.find((value) => value === submittedCategory)
        : undefined;
    const description =
      typeof submittedDescription === "string" ? cleanDescription(submittedDescription) : "";
    if (!validCategory || description.length < 10 || description.length > 2000) {
      return jsonResponse({ error: "Check the problem category and description." }, 400);
    }

    const submittedPhoto = form.get("photo");
    let photo: File | null = null;
    if (submittedPhoto instanceof File && submittedPhoto.size > 0) photo = submittedPhoto;
    else if (
      submittedPhoto !== null &&
      (typeof submittedPhoto !== "string" || submittedPhoto.length > 0)
    ) {
      return jsonResponse({ error: "Choose a valid photo file." }, 400);
    }

    if (!(await reserveSubmission(request, parsedClaim.data.studentNumber, "submit"))) {
      return jsonResponse({ error: "Too many attempts. Please try again later." }, 429);
    }

    const { supabaseAdmin } = await import("@/integrations/supabase/client.server");
    const reportId = randomUUID();
    const reference = createPublicReportReference();
    let photoPath: string | null = null;
    if (photo) {
      if (photo.size > 8 * 1024 * 1024) {
        return jsonResponse({ error: "Choose a JPEG, PNG or WebP photo under 8 MB." }, 400);
      }
      const extensionByType: Record<string, string> = {
        "image/jpeg": "jpg",
        "image/png": "png",
        "image/webp": "webp",
      };
      const extension = extensionByType[photo.type];
      if (!extension) {
        return jsonResponse({ error: "Choose a JPEG, PNG or WebP photo under 8 MB." }, 400);
      }

      photoPath = `student-reports/${reportId}.${extension}`;
      let validated: Awaited<ReturnType<typeof validateReportPhoto>>;
      try {
        validated = await validateReportPhoto(new Uint8Array(await photo.arrayBuffer()), photoPath);
      } catch (error) {
        return jsonResponse(
          {
            error:
              error instanceof Error
                ? error.message
                : "The uploaded photo is not a valid supported image.",
          },
          400,
        );
      }
      const { error: uploadError } = await supabaseAdmin.storage
        .from("report-photos")
        .upload(photoPath, validated.bytes, {
          contentType: validated.contentType,
          upsert: false,
        });
      if (uploadError) throw new Error("Could not upload the report photo.");
    }

    const { data: inserted, error: insertError } = await supabaseAdmin
      .from("maintenance_reports")
      .insert({
        id: reportId,
        report_reference: reference,
        student_id: null,
        student_identity_verified: false,
        claimed_student_number: parsedClaim.data.studentNumber,
        claimed_room_number: parsedClaim.data.roomNumber,
        claimed_first_name: parsedClaim.data.firstName,
        claimed_surname: parsedClaim.data.surname,
        category: validCategory,
        description,
        photo_path: photoPath,
      })
      .select("report_reference")
      .single();
    if (insertError) {
      if (photoPath) {
        const { error: cleanupError } = await supabaseAdmin.storage
          .from("report-photos")
          .remove([photoPath]);
        if (cleanupError) {
          throw new Error(
            `Could not save the report. Photo cleanup failed: ${cleanupError.message}`,
          );
        }
      }
      throw new Error("Could not submit the maintenance report.");
    }

    return jsonResponse({ reference: inserted.report_reference }, 201);
  } catch (error) {
    const errorMessage = error instanceof Error ? error.message : "";
    console.error("[Student report] Request failed.", errorMessage || "UnknownError");
    const configurationMissing =
      errorMessage.startsWith("Missing required server environment variable:") ||
      errorMessage.startsWith("Missing Supabase environment variable(s):");
    return jsonResponse(
      {
        error: configurationMissing
          ? "The reporting service is not configured. Please contact the site administrator."
          : "We couldn't process the report. Please try again later.",
      },
      503,
    );
  }
}

export const Route = createFileRoute("/api/student/reports")({
  server: {
    handlers: {
      POST: ({ request }) => handleReportRequest(request),
    },
  },
});
