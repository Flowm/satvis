import { afterEach, expect, test, vi } from "vitest";

const init = vi.hoisted(() => vi.fn());
vi.mock("posthog-js/dist/module.full.no-external", () => ({ default: { init, register: vi.fn() } }));

afterEach(() => {
  vi.unstubAllEnvs();
  vi.unstubAllGlobals();
  vi.resetModules();
  init.mockClear();
});

test.each([
  ["https://satvis.space/?scene=Sky", true],
  ["http://localhost:5173/?ref=satvis.space", false],
  ["https://preview.satvis.space/", false],
])("analytics checks the production origin of %s", async (href, allowed) => {
  vi.stubGlobal("window", { location: new URL(href), addEventListener: vi.fn() });
  vi.stubEnv("VITE_POSTHOG_KEY", "test");
  const { usePostHog } = await import("./usePostHog");
  usePostHog();
  expect(init).toHaveBeenCalledTimes(allowed ? 1 : 0);
});
