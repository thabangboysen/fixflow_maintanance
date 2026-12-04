export type AppRole = "student" | "staff" | "management" | "admin";
export type ProtectedPortal = "staff" | "management" | "admin";

export function canAccessPortal(roles: readonly AppRole[], portal: ProtectedPortal) {
  switch (portal) {
    case "staff":
      return roles.includes("staff");
    case "management":
      return roles.includes("management") || roles.includes("admin");
    case "admin":
      return roles.includes("admin");
  }
}

export type StudentAccountLink = {
  id: string;
  email: string;
  active: boolean;
  user_id: string | null;
};

export function assertStudentAccess<TStudent extends StudentAccountLink>(
  userId: string | null,
  roles: readonly AppRole[],
  student: TStudent | null,
): TStudent {
  if (
    !userId ||
    !roles.includes("student") ||
    !student ||
    !student.active ||
    student.user_id !== userId
  ) {
    throw new Error("A linked, active student account is required.");
  }
  return student;
}

export function assertStudentReportOwnership(
  studentId: string | null,
  reportStudentId: string | null,
) {
  if (!studentId || !reportStudentId || studentId !== reportStudentId) {
    throw new Error("You can only access reports belonging to your linked student account.");
  }
  return true;
}
