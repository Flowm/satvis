import { ClockStep } from "@cesium/core";

import { openSatelliteGroup } from "../support/satelliteGroup";
import { expect, test } from "../support/test";

const count = 500;
const steps = process.env.SATVIS_BENCH_REFILLS ? 720 : 4;

test("satellite positions keep a stable listener count as the clock advances", async ({ page }) => {
  await openSatelliteGroup(page, count);

  const run = await page.evaluate(
    async ({ frameCount, clockStep }) => {
      const { viewer, sats, renderLoop } = window.cc!;
      const active = sats.activeSatellites;
      renderLoop.stop();
      viewer.scene.requestRenderMode = false;
      viewer.clock.clockStep = clockStep;
      viewer.clock.shouldAnimate = true;
      // More than a quarter orbit for every satellite, so each frame triggers a refill.
      viewer.clock.multiplier = 1800;
      let frames = 0;
      let refreshes = 0;
      const pending: Promise<void>[] = [];
      viewer.scene.postRender.addEventListener(() => frames++);
      for (const sat of active) {
        const trajectory = sat.props.trajectory;
        const ensure = trajectory.ensure.bind(trajectory);
        trajectory.ensure = (time) => {
          const refill = ensure(time);
          pending.push(refill);
          return refill;
        };
      }
      const listeners = () => active.reduce((sum, sat) => sum + sat.props.trajectory.entityPosition!.definitionChanged.numberOfListeners, 0);
      const before = listeners();
      const start = performance.now();
      for (let i = 0; i < frameCount; i++) {
        viewer.render();
        // Wait for this frame's replies so slow builds cannot coalesce the next request.
        await Promise.all(pending);
        refreshes += pending.length;
        pending.length = 0;
      }
      return { elapsed: performance.now() - start, frames, refreshes, before, after: listeners() };
    },
    { frameCount: steps, clockStep: ClockStep.TICK_DEPENDENT },
  );

  if (process.env.SATVIS_BENCH_REFILLS) console.log(run);
  expect(run.frames).toBe(steps);
  expect(run.refreshes).toBe(steps * count);
  expect(run.after).toBe(run.before);
});
