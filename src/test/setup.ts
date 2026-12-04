import "@testing-library/jest-dom/vitest";
import { vi } from "vitest";

if (!import.meta.env["VITE_SUPABASE_URL"]) {
  vi.stubEnv("VITE_SUPABASE_URL", "http://127.0.0.1:54321");
}

if (!import.meta.env["VITE_SUPABASE_PUBLISHABLE_KEY"]) {
  vi.stubEnv("VITE_SUPABASE_PUBLISHABLE_KEY", "test-publishable-key");
}

Object.defineProperty(window, "scrollTo", {
  writable: true,
  value: () => {},
});

Object.defineProperty(window, "matchMedia", {
  writable: true,
  value: (query: string) => ({
    matches: false,
    media: query,
    onchange: null,
    addListener: () => {},
    removeListener: () => {},
    addEventListener: () => {},
    removeEventListener: () => {},
    dispatchEvent: () => {},
  }),
});
