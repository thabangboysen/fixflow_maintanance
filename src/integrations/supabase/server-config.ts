export function getAppOrigin() {
  const configured = process.env["APP_URL"];
  if (!configured) {
    throw new Error("Missing required server environment variable: APP_URL.");
  }

  let url: URL;
  try {
    url = new URL(configured);
  } catch {
    throw new Error("APP_URL must be an absolute HTTP or HTTPS origin.");
  }

  if (
    !["http:", "https:"].includes(url.protocol) ||
    url.username ||
    url.password ||
    url.pathname !== "/" ||
    url.search ||
    url.hash
  ) {
    throw new Error("APP_URL must be an absolute HTTP or HTTPS origin.");
  }

  return url.origin;
}
