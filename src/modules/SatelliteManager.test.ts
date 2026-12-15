import { JulianDate, Matrix3, TimeInterval } from "@cesium/core";
import { Entity, EntityCollection, SceneMode, Transforms } from "@cesium/engine";
import type { Viewer } from "@cesium/widgets";
import { createPinia, setActivePinia } from "pinia";
import { afterEach, beforeEach, describe, expect, test, vi } from "vitest";

import { useSelectedEntity } from "@/composables/useSelectedEntity";
import type { CesiumController } from "@/modules/CesiumController";
import { parseGpPayload } from "@/modules/util/gp";
import { InlinePassSource } from "@/modules/util/passSource";
import { InlineSampleSource } from "@/modules/util/sampleSource";

import { SatelliteComponentCollection } from "./SatelliteComponentCollection";
import { type DesiredScene, SatelliteManager } from "./SatelliteManager";

const TLES = [
  "ISS (ZARYA)\n1 25544U 98067A   18342.69352573  .00002284  00000-0  41838-4 0  9992\n2 25544  51.6407 229.0798 0005166 124.8351 329.3296 15.54069892145658",
  "NOAA 20\n1 43013U 17073A   18342.50000000  .00000010  00000-0  25000-4 0  9990\n2 43013  98.7400 280.0000 0001000  90.0000 270.0000 14.19500000 54000",
].join("\n");

/** The parts of a viewer the manager and its satellites touch, with entities recorded. */
function fakeViewer() {
  const listeners = () => {
    const set = new Set<() => void>();
    return { addEventListener: (listener: () => void) => (set.add(listener), () => set.delete(listener)), raise: () => set.forEach((listener) => listener()) };
  };
  const viewer = {
    clock: { currentTime: JulianDate.fromIso8601("2018-12-08T00:00:00Z"), shouldAnimate: false, onTick: listeners() },
    scene: {
      requestRender: () => {},
      primitives: { add: () => {}, remove: () => true },
      preRender: listeners(),
      postRender: listeners(),
      morphComplete: listeners(),
      mode: 3,
      globe: {},
    },
    camera: { cancelFlight: () => {}, flyTo: () => {} },
    entities: new EntityCollection(),
    selectedEntity: undefined,
    trackedEntity: undefined,
    selectedEntityChanged: listeners(),
    trackedEntityChanged: listeners(),
  };
  return viewer as unknown as Viewer;
}

const scene = (desired: Partial<DesiredScene>): DesiredScene => ({
  enabledTags: [],
  enabledSatellites: [],
  disabledSatellites: [],
  components: ["Point"],
  groundStations: [],
  overpassMode: "elevation",
  trackedSatellite: "",
  ...desired,
});

function setup() {
  const viewer = fakeViewer();
  const sats = new SatelliteManager(viewer, { samples: new InlineSampleSource(), passes: new InlinePassSource() });
  sats.addRecords(parseGpPayload(TLES), ["Test"]);
  return { sats, entityCount: () => viewer.entities.values.length };
}

beforeEach(() => {
  // The build steps a frame at a time; Node has no frames.
  vi.stubGlobal("requestAnimationFrame", (step: () => void) => setTimeout(step, 0));
  vi.stubGlobal("cancelAnimationFrame", (handle: ReturnType<typeof setTimeout>) => clearTimeout(handle));
});

afterEach(() => {
  vi.unstubAllGlobals();
});

describe("SatelliteManager", () => {
  test("visits satellites for scheduled re-cuts only while orbit tracks are on", async () => {
    const { sats } = setup();
    const { clock } = sats.viewer;
    const tick = () => {
      clock.currentTime = JulianDate.addSeconds(clock.currentTime, 10, new JulianDate());
      (clock.onTick as unknown as { raise: () => void }).raise();
    };
    sats.reconcile(scene({ enabledTags: ["Test"] }));
    await sats.buildSettled();
    const sat = sats.getSatellite("NOAA 20")!;
    const recut = vi.spyOn(sat, "recut");
    tick();
    expect(recut).not.toHaveBeenCalled();

    sats.reconcile(scene({ enabledTags: ["Test"], components: ["Point", "Orbit track"] }));
    tick();
    expect(recut).toHaveBeenCalledWith("Orbit track", clock.currentTime);
    sats.suppressComponent("Orbit track");
    tick();
    expect(recut).toHaveBeenCalledOnce();
  });

  test("builds the satellites a tag enables, each once, however often it is reconciled", async () => {
    const { sats, entityCount } = setup();

    sats.reconcile(scene({ enabledTags: ["Test"] }));
    sats.reconcile(scene({ enabledTags: ["Test"], components: ["Point", "Label"] }));
    await sats.buildSettled();

    expect(sats.activeSatellites.map((sat) => sat.props.name).toSorted()).toEqual(["ISS (ZARYA)", "NOAA 20"]);
    expect(sats.activeSatellites.every((sat) => sat.componentNames.join() === "Point,Label")).toBe(true);
    // db9f546: a reconcile while windows were in flight built a satellite twice and leaked the first.
    expect(entityCount()).toBe(4);
  });

  test("reuses pending and ready samples while groups arrive and layers change", async () => {
    vi.stubGlobal("requestAnimationFrame", () => 1);
    const samples = new InlineSampleSource();
    const samplerFor = vi.spyOn(samples, "samplerFor");
    const sats = new SatelliteManager(fakeViewer(), { samples, passes: new InlinePassSource() });
    const [first, second] = parseGpPayload(TLES);
    sats.reconcile(scene({ enabledTags: ["Test"] }));
    sats.addRecords([first!], ["Test"]);
    const { clock } = sats.viewer;
    clock.currentTime = JulianDate.addSeconds(clock.currentTime, 1, new JulianDate());
    sats.addRecords([second!], ["Other"]);
    sats.addRecords([second!], ["Test"]);
    expect(samplerFor).toHaveBeenCalledTimes(2);

    // Hold the frame until the inline replies have arrived. Reconcile can use them immediately.
    await new Promise((resolve) => setTimeout(resolve, 0));
    sats.reconcile(scene({ enabledTags: ["Test"], components: ["Point", "Label"] }));
    expect(sats.building).toBe(false);
    expect(sats.activeSatellites).toHaveLength(2);
    expect(sats.viewer.entities.values).toHaveLength(4);
  });

  test("a removed group stops holding up the build and its late replies do not create satellites", async () => {
    const { sats } = setup();
    sats.reconcile(scene({ enabledTags: ["Test"] }));
    const settled = sats.buildSettled();
    sats.reconcile(scene({}));
    expect(sats.building).toBe(false);
    await settled;
    await new Promise((resolve) => setTimeout(resolve, 0));
    expect(sats.activeSatellites).toHaveLength(0);
    expect(sats.building).toBe(false);
  });

  test("a replacement under the same key gets fresh samples even before the first reply", async () => {
    const { sats } = setup();
    const [first] = parseGpPayload(TLES);
    const [replacement] = parseGpPayload(TLES.replace("51.6407", "60.0000"));
    sats.setCustomRecords([first!]);
    sats.reconcile(scene({ enabledTags: ["Custom"] }));
    sats.setCustomRecords([replacement!]);
    await sats.buildSettled();
    expect(sats.activeSatellites.map((sat) => sat.props.entry.record)).toEqual([replacement]);
    expect(sats.viewer.entities.values).toHaveLength(1);
  });

  test("a second build after a clock jump uses its own opening windows", async () => {
    const { sats } = setup();
    sats.reconcile(scene({ enabledTags: ["Test"] }));
    const now = JulianDate.fromIso8601("2018-12-10T00:00:00Z");
    sats.viewer.clock.currentTime = now;
    sats.reconcile(scene({ enabledTags: ["Test"], components: ["Point", "Label"] }));
    await sats.buildSettled();

    expect(TimeInterval.contains(sats.getSatellite("NOAA 20")!.props.trajectory.interval!, now)).toBe(true);
  });

  test("Back to the current target cancels a track waiting on another group", async () => {
    const { sats } = setup();
    const name = "ISS (ZARYA)";
    sats.reconcile(scene({ enabledSatellites: [name] }));
    await sats.buildSettled();
    sats.viewer.trackedEntity = sats.getSatellite(name)!.defaultEntity;
    sats.reconcile(scene({ trackedSatellite: "LATE" }));
    expect(sats.pendingTrackedSatellite).toBe("LATE");
    sats.reconcile(scene({ trackedSatellite: name }));
    sats.addRecords(parseGpPayload(TLES.replace("NOAA 20", "LATE")), ["Later"]);
    await sats.buildSettled();
    expect(sats.trackedSatellite).toBe(name);
    expect(sats.getSatellite("LATE")).toBeUndefined();
  });

  test("a track-only link looks for its target in unloaded groups", () => {
    const { sats } = setup();
    const load = vi.spyOn(sats.catalog, "ensureAll").mockResolvedValue();
    sats.reconcile(scene({ trackedSatellite: "UNLOADED" }));
    expect(load).toHaveBeenCalledOnce();
    sats.reconcile(scene({ trackedSatellite: "" }));
    expect(load).toHaveBeenCalledOnce();
  });

  test("drops a satellite whose tag is switched off, and builds it again when it comes back", async () => {
    const { sats } = setup();
    sats.reconcile(scene({ enabledTags: ["Test"] }));
    await sats.buildSettled();

    sats.reconcile(scene({ enabledTags: ["Test"], disabledSatellites: ["NOAA 20"] }));
    await sats.buildSettled();
    expect(sats.activeSatellites.map((sat) => sat.props.name)).toEqual(["ISS (ZARYA)"]);

    sats.reconcile(scene({ enabledTags: ["Test"] }));
    await sats.buildSettled();
    expect(sats.activeSatellites).toHaveLength(2);
    expect(sats.getSatellite("NOAA 20")?.componentNames).toEqual(["Point"]);
  });

  test("drops a group in one change before enabling the next layers on a tracked survivor", async () => {
    const { sats } = setup();
    const { viewer } = sats;
    const groundStations = [{ lat: 48.14, lon: 11.58, name: "Munich" }];
    sats.reconcile(scene({ enabledTags: ["Test"], components: ["Point", "Label"], groundStations }));
    await sats.buildSettled();
    const kept = sats.getSatellite("ISS (ZARYA)")!;
    const leaving = sats.getSatellite("NOAA 20")!;
    const removed = Object.values(leaving.components);
    const enable = vi.spyOn(leaving, "enableComponent");
    viewer.trackedEntity = kept.defaultEntity;
    sats.groundStations[0]!.select();
    const station = viewer.selectedEntity!;
    const changes: Entity[][] = [];
    viewer.entities.collectionChanged.addEventListener((_collection, _added, dropped) => {
      if (dropped.length) changes.push(dropped);
    });

    sats.reconcile(scene({ components: ["Point", "Label", "Orbit track"], groundStations }));
    await sats.buildSettled();

    expect(changes).toHaveLength(1);
    expect(changes[0]).toEqual(expect.arrayContaining(removed));
    expect(enable).not.toHaveBeenCalled();
    expect(kept.components["Orbit track"]).toBeDefined();
    expect(viewer.trackedEntity).toBe(kept.defaultEntity);
    expect(viewer.entities.contains(station)).toBe(true);
    expect(leaving.componentNames).toEqual([]);
    expect(leaving.eventListeners).toEqual({});
  });

  test("replaces a custom satellite's elements, and keeps its satrec apart from the satnum's", async () => {
    const samples = new InlineSampleSource();
    const samplerFor = vi.spyOn(samples, "samplerFor");
    const sats = new SatelliteManager(fakeViewer(), { samples, passes: new InlinePassSource() });
    const [iss] = parseGpPayload(TLES.split("\n").slice(0, 3).join("\n"));
    const [moved] = parseGpPayload(TLES.split("\n").slice(0, 3).join("\n").replace("51.6407", "60.0000"));

    sats.setCustomRecords([iss!]);
    sats.reconcile(scene({ enabledSatellites: ["ISS (ZARYA)"] }));
    await sats.buildSettled();
    const first = sats.getSatellite("ISS (ZARYA)");
    expect(first).toBeDefined();

    sats.setCustomRecords([moved!]);
    await sats.buildSettled();
    const second = sats.getSatellite("ISS (ZARYA)");

    expect(second).toBeDefined();
    expect(second).not.toBe(first);
    expect(sats.catalog.getByName("ISS (ZARYA)")?.record).toBe(moved);
    const keys = new Set(samplerFor.mock.calls.map(([key]) => key));
    expect(keys.size).toBe(2);
    expect(keys.has("25544")).toBe(false);

    sats.setCustomRecords([]);
    await sats.buildSettled();
    expect(sats.activeSatellites).toEqual([]);
    expect(sats.catalog.entries).toHaveLength(0);
  });

  test("keeps a custom satellite apart from a group serving its name and NORAD id later", async () => {
    const sats = new SatelliteManager(fakeViewer(), { samples: new InlineSampleSource(), passes: new InlinePassSource() });
    const [custom] = parseGpPayload(TLES.split("\n").slice(0, 3).join("\n"));
    const [served] = parseGpPayload(TLES.split("\n").slice(0, 3).join("\n"));

    sats.setCustomRecords([custom!]);
    sats.addRecords([served!], ["Stations"]);
    expect(sats.catalog.entries.map((entry) => [entry.tags, entry.record === custom])).toEqual([
      [["Custom"], true],
      [["Stations"], false],
    ]);

    sats.setCustomRecords([]);
    expect(sats.catalog.getByName("ISS (ZARYA)")?.record).toBe(served);
  });

  test("tracks a custom satellite again once its replacement is built", async () => {
    const viewer = fakeViewer();
    const sats = new SatelliteManager(viewer, { samples: new InlineSampleSource(), passes: new InlinePassSource() });
    const [iss] = parseGpPayload(TLES.split("\n").slice(0, 3).join("\n"));
    const [moved] = parseGpPayload(TLES.split("\n").slice(0, 3).join("\n").replace("51.6407", "60.0000"));
    sats.setCustomRecords([iss!]);
    sats.reconcile(scene({ enabledSatellites: ["ISS (ZARYA)"] }));
    await sats.buildSettled();
    viewer.trackedEntity = sats.getSatellite("ISS (ZARYA)")!.defaultEntity;
    const track = vi.spyOn(SatelliteComponentCollection.prototype, "track");

    sats.setCustomRecords([moved!]);
    await sats.buildSettled();

    const rebuilt = sats.getSatellite("ISS (ZARYA)");
    expect(rebuilt?.props.entry.record).toBe(moved);
    expect(track.mock.contexts).toEqual([rebuilt]);
    track.mockRestore();
  });

  test("keeps the track through a morph, which Cesium clears it for, and tracks again once it ends", async () => {
    const viewer = fakeViewer();
    const sats = new SatelliteManager(viewer, { samples: new InlineSampleSource(), passes: new InlinePassSource() });
    sats.addRecords(parseGpPayload(TLES), ["Test"]);
    sats.reconcile(scene({ enabledSatellites: ["ISS (ZARYA)"] }));
    await sats.buildSettled();
    const reported: string[] = [];
    sats.onTrackedChange((name) => reported.push(name));
    const events = viewer as unknown as { trackedEntityChanged: { raise: () => void }; scene: { mode: number; morphComplete: { raise: () => void } } };
    viewer.trackedEntity = sats.getSatellite("ISS (ZARYA)")!.defaultEntity;
    const track = vi.spyOn(SatelliteComponentCollection.prototype, "track").mockImplementation(() => {});

    sats.keepTrackThroughMorph(() => {
      // As SceneTransitioner does: the track cleared as the morph starts, then the mode set.
      viewer.trackedEntity = undefined;
      events.trackedEntityChanged.raise();
      events.scene.mode = SceneMode.MORPHING;
    });
    // A reconcile mid-morph does not track: a track aborts the morph.
    sats.reconcile(scene({ enabledSatellites: ["ISS (ZARYA)"], trackedSatellite: "ISS (ZARYA)" }));
    expect(track).not.toHaveBeenCalled();
    events.scene.mode = SceneMode.SCENE3D;
    events.scene.morphComplete.raise();

    expect(reported).toEqual([]);
    expect(track.mock.contexts).toEqual([sats.getSatellite("ISS (ZARYA)")]);
    track.mockRestore();
  });

  test("a selected station receives predictions while the clock is paused", async () => {
    setActivePinia(createPinia());
    const viewer = fakeViewer();
    const sats = new SatelliteManager(viewer, { samples: new InlineSampleSource(), passes: new InlinePassSource() });
    sats.addRecords(parseGpPayload(TLES), ["Test"]);
    sats.reconcile(scene({ enabledTags: ["Test"], groundStations: [{ lat: 48.14, lon: 11.58, name: "Munich" }] }));
    await sats.buildSettled();
    sats.groundStations[0]!.select();
    vi.useFakeTimers();
    try {
      const selected = useSelectedEntity({ viewer, sats } as CesiumController);
      expect(selected.passesPending.value).toBe(true);
      await vi.advanceTimersByTimeAsync(1000);
      expect(selected.passesPending.value).toBe(false);
      expect(selected.passes.value.length).toBeGreaterThan(0);
    } finally {
      vi.useRealTimers();
    }
  });

  test("lists the drawn satellites' passes over a station once their prediction answers", async () => {
    const viewer = fakeViewer();
    const sats = new SatelliteManager(viewer, { samples: new InlineSampleSource(), passes: new InlinePassSource() });
    sats.addRecords(parseGpPayload(TLES), ["Test"]);
    sats.reconcile(scene({ enabledTags: ["Test"], groundStations: [{ lat: 48.14, lon: 11.58, name: "Munich" }] }));
    await sats.buildSettled();
    const time = viewer.clock.currentTime;

    expect(sats.stationPasses("Munich", time)).toEqual([]);
    expect(sats.stationPassesSettled(time)).toBe(false);
    await new Promise((resolve) => setTimeout(resolve, 0));

    const passes = sats.stationPasses("Munich", time);
    expect(sats.stationPassesSettled(time)).toBe(true);
    expect(new Set(passes.map((pass) => pass.name))).toEqual(new Set(["ISS (ZARYA)", "NOAA 20"]));
    expect(passes.map((pass) => pass.start)).toEqual(passes.map((pass) => pass.start).toSorted((a, b) => a - b));
    expect(sats.stationPasses("Paris", time)).toEqual([]);
  });

  test("draws a tracked satellite's orbit once, and leaves no line behind once it is let go and dropped", async () => {
    // The ICRF transform needs async-loaded IAU data that Node lacks.
    vi.spyOn(Transforms, "computeFixedToIcrfMatrix").mockImplementation(() => Matrix3.clone(Matrix3.IDENTITY));
    const viewer = fakeViewer();
    const sats = new SatelliteManager(viewer, { samples: new InlineSampleSource(), passes: new InlinePassSource() });
    const add = vi.spyOn(sats.orbits, "add");
    const remove = vi.spyOn(sats.orbits, "remove");
    sats.addRecords(parseGpPayload(TLES), ["Test"]);
    sats.reconcile(scene({ enabledSatellites: ["ISS (ZARYA)"], components: ["Point", "Orbit"] }));
    await sats.buildSettled();
    const raiseTracked = () => (viewer as unknown as { trackedEntityChanged: { raise: () => void } }).trackedEntityChanged.raise();

    viewer.trackedEntity = sats.getSatellite("ISS (ZARYA)")!.defaultEntity;
    raiseTracked();
    expect(sats.getSatellite("ISS (ZARYA)")!.components.Orbit).toBeInstanceOf(Entity);
    viewer.trackedEntity = undefined;
    raiseTracked();
    sats.reconcile(scene({ components: ["Point", "Orbit"] }));

    // A line added twice holds two slots, and its removal frees only one.
    expect(sats.activeSatellites).toEqual([]);
    expect(add.mock.calls.length).toBe(2);
    expect(remove.mock.calls.map(([line]) => line)).toEqual(add.mock.calls.map(([line]) => line));
    vi.restoreAllMocks();
  });
});
