import { afterEach, expect, test, vi } from "vitest";

const client = vi.hoisted(() => ({ init: vi.fn(), register: vi.fn(), capture: vi.fn(), captureException: vi.fn() }));
vi.mock("posthog-js/dist/module.full.no-external", () => ({ default: client }));

afterEach(() => {
  vi.unstubAllEnvs();
  vi.unstubAllGlobals();
  vi.resetModules();
  vi.clearAllMocks();
});

async function expectAnalytics(on: boolean) {
  const { usePostHog } = await import("./usePostHog");
  const posthog = usePostHog();
  const error = new Error("render");
  posthog.capture("event", { a: 1 });
  posthog.captureException(error);

  expect(posthog.enabled).toBe(on);
  expect(client.init).toHaveBeenCalledTimes(on ? 1 : 0);
  expect(client.register).toHaveBeenCalledTimes(on ? 1 : 0);
  expect(client.capture.mock.calls).toEqual(on ? [["event", { a: 1 }]] : []);
  expect(client.captureException.mock.calls).toEqual(on ? [[error]] : []);
}

test.each([
  ["https://satvis.space/?scene=Sky", "test", true],
  ["http://localhost:5173/?ref=satvis.space", "test", false],
  ["https://preview.satvis.space/", "test", false],
  ["https://satvis.space/", "", false],
])("only the production origin with a project key reaches PostHog: %s, key '%s'", async (href, key, on) => {
  vi.stubGlobal("window", { location: new URL(href), addEventListener: vi.fn() });
  vi.stubEnv("VITE_POSTHOG_KEY", key);
  await expectAnalytics(on);
});

test("analytics stays off without a window", async () => {
  vi.stubEnv("VITE_POSTHOG_KEY", "test");
  await expectAnalytics(false);
});

async function startAnalytics() {
  const page = Object.assign(new EventTarget(), { location: new URL("https://satvis.space/") });
  vi.stubGlobal("window", page);
  vi.stubEnv("VITE_POSTHOG_KEY", "test");
  await import("./usePostHog");
  return { page, beforeSend: client.init.mock.calls[0]![1].before_send };
}

test("sends ground station coordinates in whole degrees", async () => {
  const { beforeSend } = await startAnalytics();
  const event = { event: "$pageview", properties: { $current_url: "https://satvis.space/?gs=48.1234,11.5678" } };
  expect(beforeSend(event).properties.$current_url).toBe("https://satvis.space/?gs=48,11");
});

test("drops Firefox's SecurityError only between pagehide and pageshow", async () => {
  const { page, beforeSend } = await startAnalytics();
  const securityError = { type: "DOMException", value: "SecurityError: replaceState" };
  const noise = { event: "$exception", properties: { $exception_list: [securityError] } };
  const mixed = { event: "$exception", properties: { $exception_list: [securityError, { type: "Error" }] } };

  expect(beforeSend(noise)).toBe(noise);
  page.dispatchEvent(new Event("pagehide"));
  expect(beforeSend(noise)).toBeNull();
  expect(beforeSend(mixed)).toBe(mixed);
  page.dispatchEvent(new Event("pageshow"));
  expect(beforeSend(noise)).toBe(noise);
});
