import type { Page } from "@playwright/test";

import weather from "../fixtures/gp/weather.json" with { type: "json" };
import { openApp, PIXEL, selectSatellite, waitForScene } from "../support/app";
import { expect, test } from "../support/test";
import { openMenu } from "../support/ui";

const SATELLITE = "NOAA 20 (JPSS-1)";
const LAYER = "VIIRS_NOAA20_CorrectedReflectance_TrueColor_Granule";
const QUERY = `tags=&sats=${encodeURIComponent(SATELLITE)}&gs=48.1372,11.5756,Munich`;

test.use({ viewport: { width: 1280, height: 800 } });

/** The fixture predates NOAA-20's granule layer. Give it two recorded daytime passes. */
async function recordedPasses(page: Page) {
  const layer = {
    instrument: "VIIRS",
    provider: "gibs",
    layer: LAYER,
    label: "True colour",
    kind: "rgb",
    maxLevel: 9,
    format: "png",
    period: "PT6M",
    window: "P90D",
    granules: ["C2208781576-LANCEMODIS"],
  };
  const group = weather.map((sat) => (sat.OBJECT_NAME === SATELLITE ? { ...sat, metadata: { ...sat.metadata, imagery: [layer] } } : sat));
  await page.route("**/api/gp/weather.json", (route) => route.fulfill({ json: group }));
  await page.route("https://cmr.earthdata.nasa.gov/**", (route) => {
    const entry = ["2026-10-04", "2026-10-05"].map((day) => ({
      time_start: `${day}T10:00:00Z`,
      time_end: `${day}T10:06:00Z`,
      day_night_flag: "DAY",
      polygons: [["40 5 40 20 55 20 55 5 40 5"]],
    }));
    return route.fulfill({ json: { feed: { entry } } });
  });
  await page.route("https://gibs.earthdata.nasa.gov/**", (route) => route.fulfill({ contentType: "image/png", body: PIXEL }));
}

const bar = (page: Page) => page.getByRole("group", { name: "Overpass replay", exact: true });
const param = (page: Page, name: string) => new URL(page.url()).searchParams.get(name);

test("replay recorded passes, change camera, reopen the link and return to live", async ({ page }) => {
  await openApp(page, QUERY, { setup: recordedPasses, live: true });
  await selectSatellite(page, SATELLITE);
  await page.getByRole("button", { name: "Replay the last imaged overpass" }).click();
  const replay = bar(page);
  await expect(replay).toContainText(SATELLITE);
  await expect(replay).toContainText("Munich · 10-05 10:00 UTC");
  await expect(replay.getByRole("radio", { name: "Nadir camera" })).toBeChecked();
  await expect.poll(() => param(page, "replay")).toBe("Munich");
  expect(param(page, "replaylayer")).toBe(`gibs:${LAYER}`);
  expect(param(page, "imagery")).toBe(`gibs:${LAYER}`);
  expect(await page.evaluate(() => window.cc!.viewer.clock.multiplier)).toBe(30);

  await replay.getByRole("button", { name: "Previous overpass" }).click();
  await expect(replay).toContainText("10-04 10:00 UTC");
  await expect.poll(() => param(page, "time")).toMatch(/^2026-10-04T/);
  await page.reload();
  await waitForScene(page);
  await expect(replay).toContainText("Munich · 10-04 10:00 UTC");
  await expect(replay.getByRole("button", { name: "Previous overpass" })).toBeDisabled();
  await replay.getByRole("button", { name: "Next overpass" }).click();
  await expect(replay).toContainText("10-05 10:00 UTC");
  await replay.getByRole("radio", { name: "Tracking camera" }).click();
  await expect.poll(() => param(page, "track")).toBe(SATELLITE);
  await replay.getByRole("radio", { name: "Broadcast camera" }).click();
  await expect.poll(() => param(page, "track")).toBeNull();

  await replay.getByRole("button", { name: "Exit replay" }).click();
  await expect(replay).toBeHidden();
  await expect.poll(() => ["replay", "replaylayer", "imagery", "time"].map((name) => param(page, name))).toEqual([null, null, null, null]);
});

test("moving a station ends its linked replay and keeps the imagery on", async ({ page }) => {
  await openApp(page, `${QUERY}&imagery=gibs:${LAYER}&replay=Munich`, { setup: recordedPasses, live: true });
  await expect(bar(page)).toContainText("Munich");
  await openMenu(page, "Locations");
  const latitude = page.getByRole("textbox", { name: "Latitude" });
  await latitude.fill("49");
  await latitude.press("Enter");
  await expect(bar(page)).toBeHidden();
  await expect.poll(() => param(page, "replay")).toBeNull();
  expect(param(page, "replaylayer")).toBeNull();
  expect(param(page, "imagery")).toBe(`gibs:${LAYER}`);
});

test("the second of two stations with the same label survives a replay reload", async ({ page }) => {
  await openApp(page, `${QUERY}_52.52,13.405,Munich`, { setup: recordedPasses, live: true });
  await openMenu(page, "Locations");
  await page.getByRole("button", { name: "Show passes" }).nth(1).click();
  await page.getByRole("button", { name: "Replay the last imaged overpass" }).click();
  await expect.poll(() => param(page, "replay")).toBe("Munich_2");
  await expect.poll(() => param(page, "time")).toMatch(/^2026-10-05T/);
  const point = page.waitForRequest((request) => new URL(request.url()).searchParams.has("point"));
  await page.reload();
  expect(new URL((await point).url()).searchParams.get("point")).toBe("13.405,52.52");
  await expect(bar(page)).toContainText("Munich · 10-05 10:00 UTC");
});
