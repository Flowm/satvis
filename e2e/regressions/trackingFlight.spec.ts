// A pose probe once moved the camera 11,000 km, and chained flights landed more than once.

import type { Page } from "@playwright/test";

import { BLOCKED_TERRAIN, openApp, selectSatellite, waitForSky, waitTicks } from "../support/app";
import { expect, test } from "../support/test";
import { menuSwitch, openMenu, skyPlace } from "../support/ui";

const ISS = "ISS (ZARYA)";
const CSS = "CSS (TIANHE)";
const QUERY = `tags=&sats=${encodeURIComponent(ISS)},${encodeURIComponent(CSS)}`;

test.use({ viewport: { width: 1000, height: 800 }, allowConsoleErrors: BLOCKED_TERRAIN });

/** Records each change of the tracked entity, with where the camera stood at that moment. */
const recordTracking = (page: Page) =>
  page.evaluate(() => {
    const { viewer } = window.cc!;
    const changes: { name: string | undefined; at: number[] }[] = [];
    viewer.trackedEntityChanged.addEventListener(() => {
      const { x, y, z } = viewer.camera.positionWC;
      changes.push({ name: viewer.trackedEntity?.name, at: [x, y, z] });
    });
    (window as unknown as { trackingChanges: typeof changes }).trackingChanges = changes;
  });

const trackingChanges = (page: Page) => page.evaluate(() => (window as unknown as { trackingChanges: { name: string | undefined; at: number[] }[] }).trackingChanges);

const camera = (page: Page) =>
  page.evaluate(() => {
    const { x, y, z } = window.cc!.viewer.camera.positionWC;
    return [x, y, z];
  });

const metres = (a: number[], b: number[]) => Math.hypot(...a.map((value, index) => value - b[index]!));

const tracked = (page: Page) => page.evaluate(() => window.cc!.viewer.trackedEntity?.name);

/** What the Track button calls: an animated track. */
const track = (page: Page, name: string) => page.evaluate((wanted) => window.cc!.sats.activeSatellites.find((sat) => sat.props.name === wanted)!.track(true), name);

/** Stretches the next camera flight to 30 s: on SwiftShader a click can outlast Cesium's default 3 s. */
const stretchNextFlight = (page: Page) =>
  page.evaluate(() => {
    const viewerCamera = window.cc!.viewer.camera;
    const flyTo = viewerCamera.flyTo;
    viewerCamera.flyTo = (options) => {
      viewerCamera.flyTo = flyTo;
      flyTo.call(viewerCamera, { ...options, duration: 30 });
    };
  });

/** Camera still for `ticks` frames: a flight or a jump would move it. */
async function cameraHolds(page: Page, ticks = 20): Promise<number> {
  const before = await camera(page);
  await waitTicks(page, ticks);
  return metres(before, await camera(page));
}

test("track, switch and stop through the panel: no jump on landing, none on a click, back where it began", async ({ page }) => {
  await openApp(page, QUERY);
  await page.evaluate(() => (window.cc!.viewer.clock.shouldAnimate = false));
  await recordTracking(page);
  const start = await camera(page);
  const panel = page.locator(".entity-info-panel");

  await selectSatellite(page, ISS);
  await panel.getByRole("button", { name: "Track entity" }).click();
  await expect.poll(() => tracked(page)).toBe(ISS);
  // Where the flight put the camera is where tracking keeps it: millimetres measured.
  expect(metres((await trackingChanges(page)).at(-1)!.at, await camera(page))).toBeLessThan(0.1);
  expect(await cameraHolds(page)).toBeLessThan(0.1);

  await selectSatellite(page, CSS);
  await expect(panel.locator(".head__name")).toHaveText(CSS);
  expect(await cameraHolds(page, 10)).toBeLessThan(0.1);
  expect(await tracked(page)).toBe(ISS);

  await panel.getByRole("button", { name: "Track entity" }).click();
  await expect.poll(() => tracked(page)).toBe(CSS);
  expect(await cameraHolds(page)).toBeLessThan(0.1);

  await panel.getByRole("button", { name: "Track entity" }).click();
  await expect.poll(() => tracked(page)).toBeUndefined();
  await expect.poll(async () => metres(await camera(page), start), { message: "back where tracking began" }).toBeLessThan(1000);
});

test("a chain of tracks interrupted mid-flight lands once, on the last", async ({ page }) => {
  await openApp(page, QUERY);
  await page.evaluate(() => (window.cc!.viewer.clock.shouldAnimate = false));
  await recordTracking(page);

  await track(page, ISS);
  await track(page, CSS);
  await track(page, ISS);
  await expect.poll(() => tracked(page)).toBe(ISS);
  await waitTicks(page, 20);
  expect((await trackingChanges(page)).map((change) => change.name).filter(Boolean)).toEqual([ISS]);
  expect(await page.evaluate(() => window.cc!.viewer.clock.shouldAnimate)).toBe(false);
});

test("a running clock holds for the flight and runs again on landing", async ({ page }) => {
  await openApp(page, QUERY);
  expect(await page.evaluate(() => window.cc!.viewer.clock.shouldAnimate)).toBe(true);
  await track(page, ISS);
  expect(await page.evaluate(() => window.cc!.viewer.clock.shouldAnimate)).toBe(false);
  await expect.poll(() => tracked(page)).toBe(ISS);
  expect(await page.evaluate(() => window.cc!.viewer.clock.shouldAnimate)).toBe(true);
});

test("Back during a tracking flight leaves the restored entry untracked", async ({ page }) => {
  await openApp(page, `${QUERY}&scene=Columbus`);
  await openMenu(page, "Globe");
  await menuSwitch(page, "3D").click();
  await expect.poll(() => page.evaluate(() => window.cc!.viewer.scene.mode)).toBe(3);
  await selectSatellite(page, ISS);
  await recordTracking(page);
  await stretchNextFlight(page);
  await page.getByRole("button", { name: "Track entity" }).click();
  await expect.poll(() => page.evaluate(() => window.cc!.viewer.clock.shouldAnimate)).toBe(false);

  await page.goBack();
  await expect(page).toHaveURL(/scene=Columbus/);
  await expect.poll(() => page.evaluate(() => window.cc!.viewer.clock.shouldAnimate)).toBe(true);
  await waitTicks(page, 5);
  expect(await trackingChanges(page)).toEqual([]);
  expect(new URL(page.url()).searchParams.has("track")).toBe(false);
});

test("the sky view takes the camera from a flight: nothing tracked, the clock running", async ({ page }) => {
  // My location stands where the device is.
  await page.context().grantPermissions(["geolocation"]);
  await page.context().setGeolocation({ latitude: 48.1372, longitude: 11.5756 });
  await openApp(page, `${QUERY}&gs=48.1372,11.5756,Munich`);
  await recordTracking(page);
  await openMenu(page, "Sky");
  // My location must land mid-flight. A flight the sky view failed to cancel still holds the clock, which the last check catches.
  await stretchNextFlight(page);
  await track(page, ISS);
  await skyPlace(page, "My location").click();
  await waitForSky(page);
  await waitTicks(page, 20);
  expect(await tracked(page)).toBeUndefined();
  expect((await trackingChanges(page)).map((change) => change.name).filter(Boolean)).toEqual([]);
  expect(await page.evaluate(() => window.cc!.viewer.clock.shouldAnimate)).toBe(true);
});

test("the sky view drops a track still waiting on its model", async ({ page }) => {
  await page.context().grantPermissions(["geolocation"]);
  await page.context().setGeolocation({ latitude: 48.1372, longitude: 11.5756 });
  await openApp(page, `${QUERY}&gs=48.1372,11.5756,Munich`);
  await recordTracking(page);
  await openMenu(page, "Sky");
  // A model SwiftShader is still loading: the track waits for it, past the sky view's entry.
  await page.evaluate((wanted) => {
    const sat = window.cc!.sats.activeSatellites.find((candidate) => candidate.props.name === wanted)!;
    const loadedAt = performance.now() + 1500;
    Object.defineProperty(sat.model, "pending", { get: () => performance.now() < loadedAt });
  }, ISS);
  await track(page, ISS);
  await skyPlace(page, "My location").click();
  await waitForSky(page);
  // Past the model loading and a whole flight after it.
  await page.waitForTimeout(4000);
  await waitTicks(page, 20);
  expect((await trackingChanges(page)).map((change) => change.name).filter(Boolean)).toEqual([]);
});
