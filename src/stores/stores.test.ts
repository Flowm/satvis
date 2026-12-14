// The store owns the invariants, so they are asserted here. Pinia needs no DOM.
import { createPinia, setActivePinia } from "pinia";
import { beforeEach, describe, expect, test, vi } from "vitest";

import { parseGpPayload, recordName } from "@/modules/util/gp";

import { useCesiumStore } from "./cesium";
import { useCustomSatelliteStore } from "./customSatellites";
import { useSatStore } from "./sat";

beforeEach(() => {
  setActivePinia(createPinia());
});

test("old custom names that break links stay removable but out of the catalog", () => {
  const store = useCustomSatelliteStore();
  store.add(parseGpPayload('[{"OBJECT_NAME":"A,B"},{"OBJECT_NAME":"C"}]'));
  expect(store.records.map(recordName)).toEqual(["A,B", "C"]);
  expect(store.usable.map(recordName)).toEqual(["C"]);
  store.remove("A,B");
  expect(store.records.map(recordName)).toEqual(["C"]);
});

describe("setActivation", () => {
  test("omitted lists keep their current value", () => {
    const sat = useSatStore();
    sat.setActivation({ enabledTags: ["Weather"], enabledSatellites: ["ISS"], disabledSatellites: ["NOAA 19"] });
    sat.setActivation({ enabledTags: ["Weather", "Stations"] });
    expect(sat.enabledSatellites).toEqual(["ISS"]);
    expect(sat.disabledSatellites).toEqual(["NOAA 19"]);
  });

  test("drops duplicates", () => {
    const sat = useSatStore();
    sat.setActivation({ enabledTags: ["Weather", "Weather"], enabledSatellites: ["ISS", "ISS"] });
    expect(sat.enabledTags).toEqual(["Weather"]);
    expect(sat.enabledSatellites).toEqual(["ISS"]);
  });

  test("keeps the enabled and excluded lists disjoint, enable winning", () => {
    const sat = useSatStore();
    sat.setActivation({ enabledSatellites: ["ISS", "NOAA 19"], disabledSatellites: ["ISS"] });
    expect(sat.enabledSatellites).toEqual(["ISS", "NOAA 19"]);
    expect(sat.disabledSatellites).toEqual([]);
  });

  test("a caller that wants the exclusion to win passes both lists", () => {
    const sat = useSatStore();
    sat.setActivation({ enabledSatellites: ["ISS", "NOAA 19"] });
    // what toggleSat does when excluding a satellite that was individually enabled
    sat.setActivation({ disabledSatellites: ["ISS"], enabledSatellites: ["NOAA 19"] });
    expect(sat.enabledSatellites).toEqual(["NOAA 19"]);
    expect(sat.disabledSatellites).toEqual(["ISS"]);
  });

  // An equal write still fires $subscribe, which would land a history entry.
  test("committing an equal value does not replace the array", () => {
    const sat = useSatStore();
    sat.setActivation({ enabledTags: ["Weather"] });
    const before = sat.enabledTags;
    sat.setActivation({ enabledTags: ["Weather"] });
    expect(sat.enabledTags).toBe(before);
  });

  test("the guarded lists are not writable", () => {
    const sat = useSatStore();
    sat.setActivation({ enabledTags: ["Weather"] });
    const warn = vi.spyOn(console, "warn").mockImplementation(() => {});
    // @ts-expect-error enabledTags is read-only; setActivation is the way in
    sat.enabledTags = [];
    warn.mockRestore();
    expect(sat.enabledTags).toEqual(["Weather"]);
  });
});

describe("setGroundStations", () => {
  test("keeps a station on the equator and the prime meridian", () => {
    const sat = useSatStore();
    sat.setGroundStations([
      { lat: 0, lon: 11.5, name: "Equator" },
      { lat: 48.1, lon: 0 },
    ]);
    expect(sat.groundStations).toEqual([
      { lat: 0, lon: 11.5, name: "Equator" },
      { lat: 48.1, lon: 0 },
    ]);
  });

  // A `,` or `_` in a name would drop the station on the url round trip (`wireSafeName`).
  test("replaces characters a name cannot carry through the url", () => {
    const sat = useSatStore();
    sat.setGroundStations([
      { lat: 48.1, lon: 11.5, name: "Munich, DE" },
      { lat: 0, lon: 0, name: "a_b" },
      { lat: 1, lon: 1, name: "48.13°, 11.58°" },
    ]);
    expect(sat.groundStations).toEqual([
      { lat: 48.1, lon: 11.5, name: "Munich DE" },
      { lat: 0, lon: 0, name: "a b" },
      { lat: 1, lon: 1, name: "48.13° 11.58°" },
    ]);
  });

  test("a name that was only separators is no name at all", () => {
    const sat = useSatStore();
    sat.setGroundStations([{ lat: 48.1, lon: 11.5, name: " , _ " }]);
    expect(sat.groundStations).toEqual([{ lat: 48.1, lon: 11.5 }]);
  });

  test("drops unusable coordinates", () => {
    const sat = useSatStore();
    sat.setGroundStations([
      { lat: Number.NaN, lon: 11.5 },
      { lat: 48.1, lon: 11.5 },
    ]);
    expect(sat.groundStations).toEqual([{ lat: 48.1, lon: 11.5 }]);
  });

  // The url emits 4 dp, so the store must round to agree with it.
  test("rounds coordinates to 4 decimal places", () => {
    const sat = useSatStore();
    sat.setGroundStations([{ lat: 48.123456, lon: 11.987654, name: "P" }]);
    expect(sat.groundStations).toEqual([{ lat: 48.1235, lon: 11.9877, name: "P" }]);
  });

  test("dedupes stations that differ only below the stored precision", () => {
    const sat = useSatStore();
    sat.setGroundStations([
      { lat: 48.12341, lon: 11.5 },
      { lat: 48.12342, lon: 11.5 },
    ]);
    expect(sat.groundStations).toEqual([{ lat: 48.1234, lon: 11.5 }]);
  });

  test("dedupes identical stations", () => {
    const sat = useSatStore();
    sat.setGroundStations([
      { lat: 48.1, lon: 11.5, name: "Munich" },
      { lat: 48.1, lon: 11.5, name: "Munich" },
    ]);
    expect(sat.groundStations).toHaveLength(1);
  });

  test("committing an equal value does not replace the array", () => {
    const sat = useSatStore();
    sat.setGroundStations([{ lat: 48.1, lon: 11.5 }]);
    const before = sat.groundStations;
    sat.setGroundStations([{ lat: 48.1, lon: 11.5 }]);
    expect(sat.groundStations).toBe(before);
  });
});

describe("ground station edits", () => {
  const MUNICH = { lat: 48.1, lon: 11.6, name: "Munich" };
  const BERLIN = { lat: 52.5, lon: 13.4, name: "Berlin" };
  const PARIS = { lat: 48.9, lon: 2.4, name: "Paris" };

  /** Munich, Berlin and Paris, with the observer on the named one. */
  function stations(observed: string) {
    const sat = useSatStore();
    sat.setGroundStations([MUNICH, BERLIN, PARIS]);
    sat.setObserverStation(sat.groundStations.findIndex((station) => station.name === observed));
    return { sat, observed: () => sat.groundStations[sat.observerStation]?.name };
  }

  test("removing a station before the observer keeps the same station observed", () => {
    const { sat, observed } = stations("Paris");
    sat.removeGroundStation(0);
    expect(sat.groundStations.map((station) => station.name)).toEqual(["Berlin", "Paris"]);
    expect(observed()).toBe("Paris");
  });

  test("removing the observer hands it to the first station", () => {
    const { sat, observed } = stations("Berlin");
    sat.removeGroundStation(1);
    expect(observed()).toBe("Munich");
  });

  test("moving a station carries the designation with whichever station it is on", () => {
    const { sat, observed } = stations("Munich");
    sat.moveGroundStation(0, 2);
    expect(sat.groundStations.map((station) => station.name)).toEqual(["Berlin", "Paris", "Munich"]);
    expect(observed()).toBe("Munich");

    sat.moveGroundStation(1, 1);
    expect(observed()).toBe("Munich");
  });

  test("an edit that makes the observer a duplicate leaves it on the copy kept", () => {
    const { sat, observed } = stations("Berlin");
    sat.relocateGroundStation(1, "lat", MUNICH.lat);
    sat.relocateGroundStation(1, "lon", MUNICH.lon);
    sat.renameGroundStation(1, "Munich");
    expect(sat.groundStations.map((station) => station.name)).toEqual(["Munich", "Paris"]);
    expect(sat.observerStation).toBe(0);
    expect(observed()).toBe("Munich");
  });

  test("an added station leaves the observer where it was", () => {
    const { sat, observed } = stations("Berlin");
    sat.addGroundStation({ lat: 0, lon: 0 });
    expect(observed()).toBe("Berlin");
  });

  test("looking up from a new station appends it and stands on it", () => {
    const { sat, observed } = stations("Munich");
    sat.observeNewStation({ lat: 47.26921, lon: 11.40409 });
    expect(sat.groundStations.at(-1)).toEqual({ lat: 47.2692, lon: 11.4041 });
    expect(sat.observerStation).toBe(3);

    // One already listed is not added again, but is stood on.
    sat.observeNewStation(BERLIN);
    expect(sat.groundStations).toHaveLength(4);
    expect(observed()).toBe("Berlin");
  });

  test("looking up from the device moves the one Geolocation station there, first, and stands on it", () => {
    const { sat, observed } = stations("Berlin");
    sat.observeGeolocation(47.26921, 11.40409);
    expect(sat.groundStations.map((station) => station.name)).toEqual(["Geolocation", "Munich", "Berlin", "Paris"]);
    expect(sat.groundStations[0]).toEqual({ lat: 47.2692, lon: 11.4041, name: "Geolocation" });
    expect(observed()).toBe("Geolocation");

    sat.setObserverStation(2);
    sat.observeGeolocation(48.2, 16.37);
    expect(sat.groundStations.map((station) => station.name)).toEqual(["Geolocation", "Munich", "Berlin", "Paris"]);
    expect(sat.groundStations[0]).toEqual({ lat: 48.2, lon: 16.37, name: "Geolocation" });
    expect(sat.observerStation).toBe(0);
  });

  test("my location moves the Geolocation station first, keeping the observer on its station", () => {
    const { sat, observed } = stations("Berlin");
    sat.placeGeolocation(47.27, 11.4);
    expect(sat.groundStations.map((station) => station.name)).toEqual(["Geolocation", "Munich", "Berlin", "Paris"]);
    expect(observed()).toBe("Berlin");

    sat.moveGroundStation(0, 3);
    sat.setObserverStation(3);
    sat.placeGeolocation(48.2, 16.37);
    expect(sat.groundStations.map((station) => station.name)).toEqual(["Geolocation", "Munich", "Berlin", "Paris"]);
    expect(sat.groundStations[0]).toEqual({ lat: 48.2, lon: 16.37, name: "Geolocation" });
    expect(observed()).toBe("Geolocation");
  });

  test("a walk moves the observer's station, keeping its name and place", () => {
    const { sat } = stations("Berlin");
    sat.repositionObserver(52.52, 13.41);
    expect(sat.groundStations[1]).toEqual({ lat: 52.52, lon: 13.41, name: "Berlin" });
    expect(sat.observerStation).toBe(1);
  });
});

describe("setLayers", () => {
  test("keeps a single base layer with its overlays", () => {
    const cesium = useCesiumStore();
    cesium.setLayers(["NaturalEarth", "Nextrad"]);
    expect(cesium.layers).toEqual(["NaturalEarth", "Nextrad"]);
  });

  test("the last base layer wins and overlays survive", () => {
    const cesium = useCesiumStore();
    cesium.setLayers(["NaturalEarth", "Nextrad", "ArcGis"]);
    expect(cesium.layers).toEqual(["Nextrad", "ArcGis"]);
  });

  test("a url naming two base layers resolves to one", () => {
    const cesium = useCesiumStore();
    cesium.setLayers(["ArcGis", "OSM"]);
    expect(cesium.layers).toEqual(["OSM"]);
  });

  test("drops unknown providers", () => {
    const cesium = useCesiumStore();
    cesium.setLayers(["ArcGis", "Bogus", "Nextrad"]);
    expect(cesium.layers).toEqual(["ArcGis", "Nextrad"]);
  });

  test("preserves the alpha suffix", () => {
    const cesium = useCesiumStore();
    cesium.setLayers(["ArcGis_0.5", "Nextrad"]);
    expect(cesium.layers).toEqual(["ArcGis_0.5", "Nextrad"]);
  });

  test("layers is not writable", () => {
    const cesium = useCesiumStore();
    const warn = vi.spyOn(console, "warn").mockImplementation(() => {});
    // @ts-expect-error layers is read-only; setLayers is the way in
    cesium.layers = ["ArcGis"];
    warn.mockRestore();
    expect(cesium.layers).toEqual(["NaturalEarth"]);
  });
});

describe("layer edits", () => {
  test("a new basemap goes first and replaces the old one with its opacity", () => {
    const cesium = useCesiumStore();
    cesium.setLayers(["ArcGis_0.5", "Nextrad"]);
    cesium.setBaseLayer("OSM");
    expect(cesium.layers).toEqual(["OSM", "Nextrad"]);
    expect(cesium.baseLayer).toBe("OSM");
  });

  test("reads the basemap and overlays by provider, opacity or not", () => {
    const cesium = useCesiumStore();
    cesium.setLayers(["ArcGis_0.5", "Nextrad_0.3"]);
    expect(cesium.baseLayer).toBe("ArcGis");
    expect(cesium.hasOverlay("Nextrad")).toBe(true);
  });

  test("an overlay goes on top, and off again with its opacity", () => {
    const cesium = useCesiumStore();
    cesium.setLayers(["ArcGis", "Nextrad_0.3"]);
    cesium.toggleOverlay("Nextrad", false);
    expect(cesium.layers).toEqual(["ArcGis"]);
    cesium.toggleOverlay("Nextrad", true);
    expect(cesium.layers).toEqual(["ArcGis", "Nextrad"]);
  });

  test("instrument imagery goes on top of what is shown, once, and off again", () => {
    const cesium = useCesiumStore();
    cesium.toggleInstrumentImagery("gibs:A", true);
    cesium.toggleInstrumentImagery("gibs:B", true);
    cesium.toggleInstrumentImagery("gibs:A", true);
    expect(cesium.instrumentImagery).toEqual(["gibs:B", "gibs:A"]);
    cesium.toggleInstrumentImagery("gibs:B", false);
    expect(cesium.instrumentImagery).toEqual(["gibs:A"]);
  });

  test("no basemap reads as none", () => {
    const cesium = useCesiumStore();
    cesium.setLayers(["Nextrad"]);
    expect(cesium.baseLayer).toBe("");
  });
});

describe("enterSkyView", () => {
  test("turns the terrain on", () => {
    const cesium = useCesiumStore();
    cesium.enterSkyView();
    expect(cesium.sceneMode).toBe("Sky");
    expect(cesium.terrainProvider).toBe("ReEarth");
  });

  test("keeps a terrain already chosen", () => {
    const cesium = useCesiumStore();
    cesium.terrainProvider = "Maptiler";
    cesium.enterSkyView();
    expect(cesium.terrainProvider).toBe("Maptiler");
  });

  test("keeps a terrain turned off in the sky view", () => {
    const cesium = useCesiumStore();
    cesium.enterSkyView();
    cesium.terrainProvider = "None";
    cesium.enterSkyView();
    expect(cesium.terrainProvider).toBe("None");
  });
});
