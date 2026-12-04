export type ExistingStudentContact = {
  email: string;
  phone: string | null;
  user_id: string | null;
};

export function resolveStudentImportContact(
  existing: ExistingStudentContact | null,
  incoming: { email?: string | undefined; phone?: string | undefined },
) {
  const email = incoming.email?.trim().toLowerCase();
  const phone = incoming.phone?.trim();

  if (!existing && !email) {
    throw new Error("A personal email address is required for every new student.");
  }
  if (existing?.user_id && email && email !== existing.email.trim().toLowerCase()) {
    throw new Error(
      "A linked student's email cannot be changed by CSV import. Update the account through a verified process.",
    );
  }

  const resolvedEmail = email ?? existing?.email;
  if (!resolvedEmail) throw new Error("A personal email address is required for every student.");

  return {
    email: resolvedEmail,
    phone: phone || existing?.phone || null,
  };
}
