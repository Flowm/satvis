import { createPinia, setActivePinia } from "pinia";
import { expect, test, vi } from "vitest";
import { createApp, nextTick } from "vue";

import type { CesiumController } from "@/modules/CesiumController";
import type { RecordedOverpass } from "@/modules/passImagery";
import { useCesiumStore } from "@/stores/cesium";
import { useSatStore } from "@/stores/sat";

import { controllerKey } from "./useController";
import { useOverpassReplay } from "./useOverpassReplay";

vi.mock("@/modules/overpassReplay", async (importOriginal) => ({
  ...(await importOriginal<typeof import("@/modules/overpassReplay")>()),
  stationOverpasses: vi.fn().mockResolvedValue([]),
}));

test("only an explicit replay step switches layers, and removing the layer or station ends the camera", async () => {
  setActivePinia(createPinia());
  const store = useCesiumStore();
  const stations = useSatStore();
  stations.setGroundStations([{ name: "Munich", lat: 48, lon: 11 }]);
  const entries = ["A", "B", "C"].map((name) => ({
    name,
    metadata: { imagery: [{ instrument: "VIIRS", provider: "cmr", layer: name, label: "Outlines", kind: "outline", period: "PT6M", granules: ["C"] }] },
  }));
  const endReplayCamera = vi.fn();
  const controller = {
    sats: { catalog: { entries, getByName: () => undefined } },
    viewer: { clock: { multiplier: 30 } },
    keepViewBeforeReplay: vi.fn(),
    replay: vi.fn(),
    endReplayCamera,
  };
  const app = createApp({}).provide(controllerKey, controller as unknown as CesiumController);
  const { replay, start, stepTo } = app.runWithContext(useOverpassReplay);
  const step = (satellite: string) =>
    ({
      layer: { token: "cmr:" + satellite },
      satellite,
      station: "Munich",
      point: { latitude: 48, longitude: 11 },
      overpass: { start: Date.parse("2026-10-05T10:00Z") },
    }) as RecordedOverpass;
  const b = step("B");
  const c = step("C");
  const paris = { ...step("A"), station: "Paris", point: { latitude: 49, longitude: 2 } };
  const munich = { name: "Munich", lat: 48, lon: 11 };
  stations.setGroundStations([munich, { name: "Paris", lat: 49, lon: 2 }]);
  start(b, [b, c, paris]);
  expect(store.time).toBe("2026-10-05T09:55Z");
  await nextTick();
  expect(replay.value?.steps).toHaveLength(3);
  stations.setGroundStations([munich, { name: "Paris", lat: 50, lon: 2 }]);
  expect(replay.value?.steps).toEqual([b, c]);
  stations.setGroundStations([munich]);
  stepTo(paris);
  expect(store.replayStation).toBe("Munich");
  expect(controller.replay).toHaveBeenCalledTimes(1);
  await nextTick();
  store.toggleInstrumentImagery("cmr:A", true);
  expect(store.instrumentImagery).toEqual(["cmr:B", "cmr:A"]);
  expect(store.replayLayer).toBe("cmr:B");
  await nextTick();
  expect(replay.value?.satellite).toBe("B");
  stepTo(c);
  await nextTick();
  expect(replay.value?.satellite).toBe("C");
  expect(endReplayCamera).not.toHaveBeenCalled();

  store.toggleInstrumentImagery("cmr:C", false);
  await nextTick();
  expect(store.instrumentImagery).toEqual(["cmr:A"]);
  expect(store.replayStation).toBe("");
  expect(endReplayCamera).toHaveBeenCalledWith({ returnView: false });

  start(b, [b]);
  await nextTick();
  stations.setGroundStations([]);
  await nextTick();
  expect(store.replayStation).toBe("");
  expect(endReplayCamera).toHaveBeenCalledTimes(2);

  stations.setGroundStations([{ name: "Munich", lat: 48, lon: 11 }]);
  start(c, [c]);
  await nextTick();
  // A bookmark can replace the whole replay without remounting the app.
  store.$patch({ instrumentImagery: ["cmr:B", "cmr:A"], replayStation: "Munich", replayLayer: "cmr:B" });
  await nextTick();
  expect(replay.value?.satellite).toBe("B");
  expect(replay.value?.steps).toEqual([]);
  expect(endReplayCamera).toHaveBeenCalledTimes(3);

  store.$patch({ instrumentImagery: [], replayStation: "", replayLayer: "" });
  await nextTick();
  expect(replay.value).toBeUndefined();
  expect(endReplayCamera).toHaveBeenCalledTimes(4);

  // Older links identify the replay by the last granule layer.
  store.$patch({ instrumentImagery: ["cmr:A", "cmr:C"], replayStation: "Munich" });
  await nextTick();
  expect(replay.value?.satellite).toBe("C");
  // Another bookmark can use the same label and layer at a different location.
  stations.setGroundStations([{ ...munich, lon: 12 }]);
  await nextTick();
  expect(store.replayStation).toBe("Munich");
  expect(store.replayLayer).toBe("cmr:C");
  expect(replay.value?.station.point).toEqual({ latitude: 48, longitude: 12 });
  expect(replay.value?.steps).toEqual([]);
  expect(endReplayCamera).toHaveBeenCalledTimes(5);

  const namesake = { ...munich, lon: 12 };
  const second = { ...c, point: { latitude: 48, longitude: 12 } };
  stations.setGroundStations([munich, namesake]);
  start(second, [c, second]);
  await nextTick();
  expect(replay.value?.station.point).toEqual(second.point);
  expect(store.replayStation).toBe("Munich_2");
  stations.moveGroundStation(1, -1);
  await nextTick();
  expect(store.replayStation).toBe("Munich");
  expect(replay.value?.station.point).toEqual(second.point);
  expect(replay.value?.steps).toHaveLength(2);
  stepTo(c);
  await nextTick();
  expect(replay.value?.station.point).toEqual(c.point);
  expect(store.replayStation).toBe("Munich_2");

  // Editing the current station ends the replay, even with a namesake still present.
  stations.relocateGroundStation(1, "lon", 13);
  await nextTick();
  expect(replay.value).toBeUndefined();
  expect(store.replayStation).toBe("");
  expect(store.replayLayer).toBe("");
  expect(store.instrumentImagery).toContain("cmr:C");
  expect(endReplayCamera).toHaveBeenLastCalledWith({ returnView: false });
});
