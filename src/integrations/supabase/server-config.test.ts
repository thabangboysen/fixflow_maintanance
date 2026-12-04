import { afterEach, describe, expect, it, vi } from "vitest";
import { getAppOrigin } from "./server-config";

describe("getAppOrigin", () => {
  afterEach(() => {
    vi.unstubAllEnvs();
  });

  it("uses only the configured HTTP(S) application origin", () => {
    vi.stubEnv("APP_URL", "https://fixflow.example/");

    expect(getAppOrigin()).toBe("https://fixflow.example");
  });

  it("rejects a missing or non-origin application URL", () => {
    vi.stubEnv("APP_URL", "");
    expect(() => getAppOrigin()).toThrow(/APP_URL/);

    vi.stubEnv("APP_URL", "https://fixflow.example/redirect?next=https://attacker.example");
    expect(() => getAppOrigin()).toThrow(/APP_URL/);
  });
});
