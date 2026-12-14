import { openApp, waitForSky, waitTicks } from "../support/app";
import { expect, test } from "../support/test";

test("the sky camera clears a coarse valley tile until it refines", async ({ page }) => {
  await openApp(page, "scene=Sky&gs=46.5935,7.9091,Lauterbrunnen");
  await waitForSky(page);
  // Only the two elevations are synthetic. Cesium decides when the eye is underground.
  await page.evaluate(() => {
    const { viewer, skyView } = window.cc!;
    viewer.scene.globe.getHeight = () => 850;
    skyView.setGroundHeight(800);
  });
  const altitude = () => page.evaluate(() => window.cc!.viewer.camera.positionCartographic.height);
  await expect.poll(altitude).toBeCloseTo(852, 2);
  await waitTicks(page, 5);
  expect(await altitude()).toBeCloseTo(852, 2);
  await page.evaluate(() => {
    window.cc!.viewer.scene.globe.getHeight = () => 800;
    window.cc!.viewer.scene.requestRender();
  });
  await expect.poll(altitude).toBeCloseTo(802, 2);
});
