import { openApp } from "../support/app";
import { openSatelliteGroup, satelliteGroupRecords } from "../support/satelliteGroup";
import { expect, test } from "../support/test";

const benchmark = !!process.env.SATVIS_BENCH_GROUPS;
const count = benchmark ? 12000 : 100;

for (const startWithOrbits of [true, false]) {
  test(`shrinking a group while ${startWithOrbits ? "keeping" : "enabling"} both orbit layers`, async ({ page }) => {
    await openSatelliteGroup(page, count);
    const run = await page.evaluate(async (withOrbits) => {
      const { viewer, sats, renderLoop } = window.cc!;
      renderLoop.stop();
      viewer.scene.requestRenderMode = false;
      viewer.clock.shouldAnimate = false;
      const scene = {
        enabledTags: ["Resource"],
        enabledSatellites: [],
        disabledSatellites: [],
        components: ["Point", "Orbit", "Orbit track"],
        groundStations: [],
        overpassMode: "elevation",
        trackedSatellite: "",
      };
      const active = sats.activeSatellites;
      const kept = active.slice(-active.length / 100);
      if (withOrbits) sats.reconcile(scene);
      await sats.buildSettled();
      viewer.render();
      // Finish the previous group's GPU work before timing the next frame.
      const gl = viewer.scene.canvas.getContext("webgl2")!;
      gl.readPixels(0, 0, 1, 1, gl.RGBA, gl.UNSIGNED_BYTE, new Uint8Array(4));

      let frames = 0;
      viewer.scene.postRender.addEventListener(() => frames++);
      const start = performance.now();
      sats.reconcile({ ...scene, enabledTags: [], enabledSatellites: kept.map((sat) => sat.props.name) });
      await sats.buildSettled();
      viewer.render();
      const elapsed = performance.now() - start;
      const complete = kept.every((sat) => sats.getSatellite(sat.props.name) === sat && scene.components.every((name) => sat.components[name]));
      return { elapsed, frames, before: active.length, after: sats.activeSatellites.length, entities: viewer.entities.values.length, complete };
    }, startWithOrbits);
    if (benchmark) console.log(run);
    expect(run).toMatchObject({ frames: 1, before: count, after: count / 100, entities: count / 100, complete: true });
  });
}

test("opening the catalog during a group build samples each satellite once", async ({ page }) => {
  // The fixture registers four groups. Match the default preset's eighteen for the benchmark.
  const extra = benchmark ? 14 : 0;
  const records = satelliteGroupRecords(count);
  await openApp(page, "tags=&elements=Point&scene=3D&bench=true", {
    satellites: false,
    renderScale: 1,
    setup: async (target) => {
      await target.route("**/api/gp/resource.json", (route) => route.fulfill({ json: records }));
      for (let i = 0; i < extra; i++) {
        const group = satelliteGroupRecords(100, count + i * 100);
        await target.route(`**/api/gp/extra${i}.json`, (route) => route.fulfill({ json: group }));
      }
    },
  });
  const result = await page.evaluate(async (extraGroups) => {
    const { sats, viewer } = window.cc!;
    await sats.catalog.ensureTags(["Resource"]);
    sats.catalog.registerGroups(Array.from({ length: extraGroups }, (_, i) => [`extra${i}`, [`Extra ${i}`]]));
    viewer.clock.shouldAnimate = false;
    viewer.scene.requestRenderMode = false;
    let samples = 0;
    const post = Worker.prototype.postMessage;
    Worker.prototype.postMessage = function (message, ...args) {
      for (const command of message?.commands ?? []) {
        if (command.kind === "sample") samples++;
      }
      Reflect.apply(post, this, [message, ...args]);
    };
    const start = performance.now();
    sats.reconcile({
      enabledTags: ["Resource"],
      enabledSatellites: [],
      disabledSatellites: [],
      components: ["Point"],
      groundStations: [],
      overpassMode: "elevation",
      trackedSatellite: "",
    });
    await sats.catalog.ensureAll();
    await sats.buildSettled();
    viewer.render();
    const elapsed = performance.now() - start;
    Worker.prototype.postMessage = post;
    return { elapsed, samples, active: sats.activeSatellites.length, loaded: sats.catalog.allLoaded };
  }, extra);
  if (benchmark) console.log(result);
  expect(result).toMatchObject({ samples: count, active: count, loaded: true });
});
