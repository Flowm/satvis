import { readFileSync } from "node:fs";

import type { Page } from "@playwright/test";

import { openApp } from "./app";

/** A repeatable group of low orbits. Keep the mean motion below 15.5 revolutions a day even for a large group. */
export function satelliteGroupRecords(count: number, offset = 0) {
  const base = JSON.parse(readFileSync(new URL("../fixtures/gp/resource.json", import.meta.url), "utf8"))[0];
  return Array.from({ length: count }, (_, i) => ({
    ...base,
    OBJECT_NAME: "Test " + (offset + i),
    NORAD_CAT_ID: 70000 + offset + i,
    INCLINATION: [25, 52, 53, 70, 87, 98][i % 6],
    MEAN_MOTION: 14 + (i % 1500) / 1000,
    MEAN_ANOMALY: (i * 137.5) % 360,
    RA_OF_ASC_NODE: (i * 0.203) % 360,
  }));
}

export async function openSatelliteGroup(page: Page, count: number): Promise<void> {
  const records = satelliteGroupRecords(count);
  await openApp(page, "tags=Resource&elements=Point&scene=3D&bench=true", {
    renderScale: 1,
    setup: async (target) => {
      await target.route("**/api/gp/resource.json", (route) => route.fulfill({ json: records }));
    },
  });
  await page.waitForFunction(() => "bench" in window);
}
