import { z } from "zod";

function cleanClaim(value: string) {
  let printable = "";
  for (const character of value.normalize("NFKC")) {
    const codePoint = character.codePointAt(0);
    printable +=
      codePoint !== undefined && (codePoint <= 0x1f || (codePoint >= 0x7f && codePoint <= 0x9f))
        ? " "
        : character;
  }
  return printable.replace(/\s+/g, " ").trim();
}

function claimField(maximumLength: number, label: string) {
  return z
    .string()
    .transform(cleanClaim)
    .pipe(
      z
        .string()
        .min(1, `${label} is required.`)
        .max(maximumLength, `${label} must be ${maximumLength} characters or fewer.`),
    );
}

export const publicStudentReportClaimSchema = z.object({
  studentNumber: claimField(32, "Student number"),
  roomNumber: claimField(40, "Room number"),
  firstName: claimField(80, "First name"),
  surname: claimField(80, "Surname"),
});

export type PublicStudentReportClaim = z.infer<typeof publicStudentReportClaimSchema>;
