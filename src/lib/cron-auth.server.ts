import { timingSafeEqual } from "node:crypto";

export function hasValidCronAuthorization(request: Request, expectedSecret: string | undefined) {
  if (!expectedSecret) return false;
  const authorization = request.headers.get("authorization");
  if (!authorization?.startsWith("Bearer ")) return false;

  const provided = Buffer.from(authorization.slice("Bearer ".length));
  const expected = Buffer.from(expectedSecret);
  return provided.length === expected.length && timingSafeEqual(provided, expected);
}
