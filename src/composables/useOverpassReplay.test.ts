import { createPinia, setActivePinia } from "pinia";
import { expect, test, vi } from "vitest";
import { createApp, nextTick } from "vue";

import type { CesiumController } from "@/modules/CesiumController";
import type { RecordedOverpass } from "@/modules/passImagery";
import { useCesiumStore } from "@/stores/cesium";
import { useSatStore } from "@/stores/sat";

import { controllerKey } from "./useController";
import { useOverpassReplay } from "./useOverpassReplay";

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
    sats: { catalog: { entries, getByName: () => undefined }, stationPoint: () => ({ latitude: 48, longitude: 11 }) },
    viewer: { clock: { multiplier: 30 } },
    keepViewBeforeReplay: vi.fn(),
    replay: vi.fn(),
    endReplayCamera,
  };
  const app = createApp({}).provide(controllerKey, controller as unknown as CesiumController);
  const { replay, start, stepTo } = app.runWithContext(useOverpassReplay);
  const step = (satellite: string) => ({ layer: { token: "cmr:" + satellite }, satellite, station: "Munich", overpass: { start: 1000 } }) as RecordedOverpass;
  const b = step("B");
  const c = step("C");
  store.toggleInstrumentImagery("cmr:A", true);
  start(b, [b, c]);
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
});
