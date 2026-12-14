import { afterEach, beforeEach, expect, test, vi } from "vitest";

import type { Pass } from "@/modules/PassPredictor";

import { notifyPasses } from "./passNotifications";

const showNotification = vi.fn(async () => {});
const requestPermission = vi.fn(async () => "granted");
const getRegistration = vi.fn(async () => ({ active: {}, showNotification }));
const pass = (name: string, minutes: number, groundStationName = "Munich") => ({ name, groundStationName, start: Date.now() + minutes * 60_000 }) as Pass;

beforeEach(() => {
  vi.useFakeTimers();
  vi.stubGlobal("window", { Notification: {}, webkit: {} });
  vi.stubGlobal("Notification", { permission: "default", requestPermission });
  vi.stubGlobal("navigator", { serviceWorker: { getRegistration } });
});

afterEach(() => {
  vi.unstubAllGlobals();
  vi.useRealTimers();
  vi.clearAllMocks();
});

test("asks once and keeps simultaneous passes over different stations and by different satellites", async () => {
  const passes = [pass("A", 10), pass("B", 10), pass("A", 10, "Paris")];
  expect(await notifyPasses(passes)).toBe(3);
  expect(requestPermission).toHaveBeenCalledOnce();
  expect(getRegistration).toHaveBeenCalledOnce();
  expect(await notifyPasses(passes)).toBe(0);
  await vi.advanceTimersByTimeAsync(10 * 60_000);
  expect(showNotification).toHaveBeenCalledTimes(6);
});

test("skips expired and out-of-range passes before asking permission", async () => {
  expect(await notifyPasses([pass("A", -1), pass("B", 30 * 1440)])).toBe(0);
  expect(requestPermission).not.toHaveBeenCalled();
  expect(vi.getTimerCount()).toBe(0);
});

test("reports denied permission and missing registration without scheduling", async () => {
  requestPermission.mockResolvedValueOnce("denied");
  expect(await notifyPasses([pass("C", 10)])).toBeUndefined();
  expect(getRegistration).not.toHaveBeenCalled();
  vi.stubGlobal("navigator", { serviceWorker: { getRegistration: async () => undefined } });
  expect(await notifyPasses([pass("C", 10)])).toBeUndefined();
  expect(vi.getTimerCount()).toBe(0);
});
