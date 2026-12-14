// The one place store state becomes globe state. Only what the globe reports travels
// back, as callbacks: the tracked satellite, the sky view's observer, a globe pick and a
// surface model that failed.

import { JulianDate } from "@cesium/core";
import { nextTick, watch } from "vue";

import { currentPosition } from "@/composables/useGeolocation";
import { useToastProxy } from "@/composables/useToastProxy";
import { type DrawnImagery, readImageryList, shortImageryLabel } from "@/config/instrumentImagery";
import type { FrameRate } from "@/config/rendering";
import { satelliteModel } from "@/config/satelliteMetadata";
import { BUILTIN_STAR_MAP, starMapRecovery } from "@/config/starMaps";
import { surfaceModelLabel } from "@/config/surfaceModels";
import { SKY_MODE } from "@/config/viewModes";
import { isOffPresent } from "@/modules/util/clockDeck";
import { sameValue } from "@/modules/util/equality";
import type { GpRecord } from "@/modules/util/gp";
import { toMinuteIso } from "@/modules/util/urlCodec";
import { adjustUrlDefault, arrivalParam } from "@/modules/util/urlSync";
import type { UnseenMode } from "@/modules/util/visibility";
import { useCesiumStore } from "@/stores/cesium";
import { useCustomSatelliteStore } from "@/stores/customSatellites";
import { useSatStore } from "@/stores/sat";

import { terrainLabel } from "./CesiumLayerProviders";
import { activeTargetEntries } from "./satelliteActivation";
import type { CatalogEntry } from "./SatelliteCatalog";
import type { DesiredScene } from "./SatelliteManager";
import type { Observer } from "./skyGeometry";

/** Enough to keep a fast clock multiplier from hammering the history api. */
const MIN_CLOCK_WRITE_MS = 1000;

/** How many active satellites a component may draw on, and which of them it draws on. */
interface ComponentBudget {
  limit: number;
  /** Every active satellite when absent. */
  counts?: (entry: CatalogEntry) => boolean;
}

/**
 * Above its limit a component is switched off. Labels become unreadable on a 1080p
 * globe; the ground station link costs about 8 µs per satellite a frame; a 3D model
 * about 52 µs, which held 60 fps to about 230 models on an M4 Pro (Starlink, where
 * 11,000 models ran at 1.7 fps with a 2.4 GB heap). Only a satellite with a model file
 * draws one, so only those count against it.
 */
const COMPONENT_BUDGETS: Record<string, ComponentBudget> = {
  Label: { limit: 200 },
  "Ground station link": { limit: 500 },
  "3D model": { limit: 200, counts: (entry) => satelliteModel(entry.metadata) !== undefined },
};

/** The part of `CesiumController` this file uses, so a test can stand in without WebGL. */
export interface SceneTarget {
  imageryLayers: string[];
  instrumentImagery: readonly DrawnImagery[];
  terrainProvider: string;
  cameraMode: string;
  pixelRatio: string;
  msaa: string;
  frameRate: FrameRate;
  requestRenderMode: boolean;
  background: boolean;
  pickMode: boolean;
  readonly skyView: {
    readonly active: boolean;
    enter(observer: Observer): Promise<void>;
    exit(): Promise<void>;
  };
  readonly skyInteraction: {
    unseen: UnseenMode;
    start(): void;
    stop(): void;
    onObserverMove(callback: (observer: Observer) => void): void;
  };
  readonly sats: {
    reconcile(desired: DesiredScene): void;
    onTrackedChange(callback: (name: string) => void): void;
    cancelPendingTrack(): void;
    onCatalogChange(callback: () => void): void;
    setCustomRecords(records: readonly GpRecord[]): void;
    readonly catalog: { readonly entries: readonly CatalogEntry[]; readonly allLoaded: boolean; ensureAll(): Promise<void> };
  };
  readonly viewer: {
    readonly clock: {
      readonly currentTime: JulianDate;
      readonly onTick: { addEventListener(listener: () => void): () => void };
    };
  };
  applySurfaceModel(surfaceModel: string, viewMode: string): Promise<void>;
  applyStarMap(starMap: string): Promise<void>;
  onGlobePick(callback: (lat: number, lon: number) => void): void;
  onSurfaceFailure(callback: (name: string, error: unknown) => void): void;
  onTerrainFailure(callback: (name: string, error: unknown) => void): void;
  suppressCameraMode(): void;
  releaseCameraMode(): void;
  morphTo(mode: string): void;
  setTime(time: string): void;
  goLive(): void;
}

/** Copied, so the scene SatelliteManager diffs against never changes under it. */
export const desiredScene = (satStore: ReturnType<typeof useSatStore>): DesiredScene => ({
  enabledTags: [...satStore.enabledTags],
  enabledSatellites: [...satStore.enabledSatellites],
  disabledSatellites: [...satStore.disabledSatellites],
  components: [...satStore.enabledComponents],
  groundStations: satStore.groundStations.map((station) => ({ ...station })),
  overpassMode: satStore.overpassMode,
  trackedSatellite: satStore.trackedSatellite,
});

export function startSceneSync(cc: SceneTarget): void {
  const cesiumStore = useCesiumStore();
  const satStore = useSatStore();
  const customStore = useCustomSatelliteStore();

  // Immediate: the viewer has no base layer until this. Nothing may correct the stack
  // later, or it races the route preset's hydration (e2e/regressions/baseMap.spec.ts).
  watch(
    () => cesiumStore.layers,
    (layers) => {
      cc.imageryLayers = [...layers];
    },
    { deep: true, immediate: true },
  );
  watch(
    () => cesiumStore.terrainProvider,
    (name) => {
      cc.terrainProvider = name;
    },
  );
  // Not immediate: the viewer starts with the built-in sky box.
  watch(
    () => cesiumStore.starMap,
    (name) => {
      void applyStarMap(name);
    },
  );

  async function applyStarMap(name: string): Promise<void> {
    // `background: false` removed the sky box on purpose.
    if (!cesiumStore.background) {
      return;
    }
    try {
      await cc.applyStarMap(name);
    } catch (error) {
      const recovery = starMapRecovery(name);
      console.warn(`Star map ${name} could not be loaded, falling back to ${BUILTIN_STAR_MAP}.${recovery ? ` Run \`${recovery}\` to build it.` : ""}`, error);
      // A newer switch may have overtaken the failed one. Writing the built-in over
      // itself is no change, so a failing built-in cannot loop.
      if (cesiumStore.starMap === name) {
        cesiumStore.starMap = BUILTIN_STAR_MAP;
      }
    }
  }
  // Back to None so the radio, the url and the scene agree. The usual cause is an ion
  // token not valid for this origin, so say so.
  cc.onSurfaceFailure((name, error) => {
    cesiumStore.surfaceModel = "None";
    useToastProxy().add({
      title: `${surfaceModelLabel(name)} unavailable`,
      description: `${error instanceof Error ? error.message : "The tileset could not be loaded"}. Cesium ion needs a token valid for this origin.`,
      color: "warning",
    });
  });
  // As a surface model's. Only the Map panel's own choice: World Terrain under OSM
  // Buildings is not one, and that failure reports the buildings.
  cc.onTerrainFailure((name) => {
    if (cesiumStore.terrainProvider !== name) {
      return;
    }
    cesiumStore.terrainProvider = "None";
    useToastProxy().add({ title: `${terrainLabel(name)} unavailable`, description: "The terrain could not be loaded.", color: "warning" });
  });
  // Immediate, because `?surface=` arrives before anything else triggers it.
  watch(
    () => [cesiumStore.surfaceModel, cesiumStore.sceneMode] as const,
    ([surfaceModel, viewMode]) => {
      void cc.applySurfaceModel(surfaceModel, viewMode);
    },
    { immediate: true },
  );
  watch(
    () => cesiumStore.unseen,
    (mode) => {
      cc.skyInteraction.unseen = mode;
    },
    { immediate: true },
  );
  // "Sky" needs an observer, so entering it can fail, and a refusal puts the mode back.
  let viewModeGeneration = 0;

  // The url echoes a refused `scene=Sky` back after the permission prompt, which
  // would ask the device again. A time window, because the echo lands within a
  // frame and a deliberate retry does not.
  const REFUSAL_ECHO_MS = 500;
  let refusedAt = Number.NEGATIVE_INFINITY;

  async function resolveObserver(generation: number): Promise<Observer | undefined> {
    // The stores hydrate independently: `?gs=` can land a tick after `?scene=`.
    await nextTick();
    if (generation !== viewModeGeneration) return undefined;
    if (!satStore.groundStations.length) {
      const fix = await currentPosition();
      // A permission prompt can outlive the view or a station chosen meanwhile.
      if (generation !== viewModeGeneration) return undefined;
      if (fix && !satStore.groundStations.length) satStore.observeGeolocation(fix.lat, fix.lon);
    }
    const station = satStore.groundStations[satStore.observerStation];
    return station && { lat: station.lat, lon: station.lon };
  }

  async function applyViewMode(mode: string, previous: string): Promise<void> {
    const generation = ++viewModeGeneration;

    if (mode !== SKY_MODE) {
      cc.skyInteraction.stop();
      // The camera is the sky view's until the flight back lands.
      await cc.skyView.exit();
      if (generation !== viewModeGeneration) {
        return;
      }
      cc.releaseCameraMode();
      cc.morphTo(mode);
      return;
    }

    const observer = await resolveObserver(generation);
    if (generation !== viewModeGeneration) {
      return;
    }
    if (!observer) {
      console.warn("Sky view needs an observer: no ground station, and no location from the device");
      // Otherwise My location in the Sky panel does nothing, which reads as a broken control.
      useToastProxy().add({
        title: "Sky view needs a location",
        description: "Allow Geolocation, or look up from one of your locations.",
        color: "warning",
      });
      refusedAt = performance.now();
      cesiumStore.sceneMode = previous === SKY_MODE ? "3D" : previous;
      return;
    }

    // Inertial is suppressed, not cleared, so ?camera=Inertial survives. Tracking is
    // cleared: there is nothing to come back to (docs/adr/0003-sky-view.md).
    cc.suppressCameraMode();
    satStore.trackedSatellite = "";
    // Its flight would land on the sky view, and the watch below untrack it again.
    cc.sats.cancelPendingTrack();
    // Untrack first, so the sky view starts from a pose in world coordinates.
    await nextTick();
    if (generation !== viewModeGeneration) {
      return;
    }
    // Interaction waits for the descent: the aim is the flight's destination.
    await cc.skyView.enter(observer);
    if (generation !== viewModeGeneration) {
      return;
    }
    cc.skyInteraction.start();
  }

  watch(
    () => cesiumStore.sceneMode,
    (mode, previous) => {
      if (mode === SKY_MODE && performance.now() - refusedAt < REFUSAL_ECHO_MS) {
        refusedAt = Number.NEGATIVE_INFINITY;
        cesiumStore.sceneMode = previous === SKY_MODE ? "3D" : previous;
        return;
      }
      void applyViewMode(mode, previous);
    },
  );

  // Nothing is tracked under the sky view: `pendingTrackedSatellite` can resolve
  // long after entry. Write the store, not `viewer.trackedEntity`, or the two race.
  watch(
    () => satStore.trackedSatellite,
    (tracked) => {
      if (tracked !== "" && cc.skyView.active) {
        satStore.trackedSatellite = "";
      }
    },
  );

  // Moving or redesignating the observer's station moves a live sky view. Removing
  // every station leaves it where it is.
  watch(
    () => satStore.groundStations[satStore.observerStation],
    (station) => {
      if (station && cc.skyView.active) {
        // `enter` moves an active view without flying.
        void cc.skyView.enter({ lat: station.lat, lon: station.lon });
      }
    },
    { deep: true },
  );
  watch(
    () => cesiumStore.cameraMode,
    (mode) => {
      cc.cameraMode = mode;
    },
  );
  watch(
    () => cesiumStore.pixelRatio,
    (ratio) => {
      cc.pixelRatio = ratio;
    },
    { immediate: true },
  );
  watch(
    () => cesiumStore.msaa,
    (rate) => {
      cc.msaa = rate;
    },
    { immediate: true },
  );
  watch(
    () => cesiumStore.frameRate,
    (rate) => {
      cc.frameRate = rate;
    },
    { immediate: true },
  );
  watch(
    () => cesiumStore.requestRenderMode,
    (on) => {
      cc.requestRenderMode = on;
    },
    { immediate: true },
  );
  watch(
    () => cesiumStore.background,
    (on) => {
      cc.background = on;
    },
  );
  watch(
    () => cesiumStore.pickMode,
    (on) => {
      cc.pickMode = on;
    },
    { immediate: true },
  );
  cc.onGlobePick((lat, lon) => {
    satStore.addGroundStation({ lat, lon });
    cesiumStore.pickMode = false;
  });

  // Asked of the catalog, so it is known before anything is built. Reads
  // catalogRevision so a lazily-loaded group re-runs it. One count per budget, joined
  // into a string so the watch fires on a changed count, not on every new array.
  const budgetCounts = (): string => {
    void satStore.catalogRevision;
    const active = [
      ...activeTargetEntries({
        entries: cc.sats.catalog.entries,
        enabledTags: satStore.enabledTags,
        enabledSatellites: satStore.enabledSatellites,
        disabledSatellites: satStore.disabledSatellites,
        trackedName: satStore.trackedSatellite || undefined,
      }).values(),
    ];
    return Object.values(COMPONENT_BUDGETS)
      .map(({ counts }) => (counts ? active.filter(counts).length : active.length))
      .join(",");
  };

  // A store write, not a suppression, and edge-triggered on the crossing, so a user
  // who re-enables a component keeps it. A component named in `elements` stays on,
  // and over budget it leaves the url default so the url keeps naming it.
  const overBudget = new Set<string>();
  const withinBudget = (components: unknown): string[] => (components as string[]).filter((component) => !overBudget.has(component));
  watch(
    budgetCounts,
    (joined) => {
      const counts = joined.split(",").map(Number);
      const named = arrivalParam("elements")?.split(",") ?? [];
      let changed = false;
      for (const [index, [component, { limit }]] of Object.entries(COMPONENT_BUDGETS).entries()) {
        if (counts[index]! <= limit) {
          changed = overBudget.delete(component) || changed;
        } else if (!overBudget.has(component)) {
          overBudget.add(component);
          changed = true;
          if (!named.includes(component)) {
            satStore.enabledComponents = satStore.enabledComponents.filter((name) => name !== component);
          }
        }
      }
      if (changed) {
        adjustUrlDefault("sat", "enabledComponents", overBudget.size > 0 ? withinBudget : undefined);
      }
    },
    { immediate: true },
  );

  watch(
    () => desiredScene(satStore),
    (next) => cc.sats.reconcile(next),
    { deep: true, immediate: true },
  );

  // `time` is null (live) exactly while the clock shows the present, as the Live dot does.
  // Off it, however it got there, `time` follows the clock to the minute, so a shared link
  // shows what the sender saw.
  const clockMinute = (): string | undefined => toMinuteIso(JulianDate.toDate(cc.viewer.clock.currentTime));

  // Only a url without `time` (Back, a bookmark) clears it off the present: the clock clears it
  // only once at the present. Without going live the clock would write `time` straight back.
  watch(
    () => cesiumStore.time,
    (pinned) => {
      if (pinned === null) {
        if (isOffPresent(JulianDate.toDate(cc.viewer.clock.currentTime).getTime(), Date.now())) {
          cc.goLive();
        }
      } else if (pinned !== (clockMinute() ?? null)) {
        cc.setTime(pinned);
      }
    },
    { immediate: true },
  );

  let lastClockWrite = 0;
  cc.viewer.clock.onTick.addEventListener(() => {
    const live = !isOffPresent(JulianDate.toDate(cc.viewer.clock.currentTime).getTime(), Date.now());
    if (live && cesiumStore.time === null) {
      return;
    }
    const now = performance.now();
    if (now - lastClockWrite < MIN_CLOCK_WRITE_MS) {
      return;
    }
    const minute = live ? null : (clockMinute() ?? null);
    if (minute === cesiumStore.time) {
      return;
    }
    lastClockWrite = now;
    cesiumStore.setTime(minute);
  });

  cc.sats.onTrackedChange((name) => {
    satStore.trackedSatellite = name;
  });

  // A walk moves the observer's ground station, keeping its name and list position
  // (docs/adr/0003-sky-view.md).
  cc.skyInteraction.onObserverMove((observer) => {
    satStore.repositionObserver(observer.lat, observer.lon);
  });

  // A layer is drawn from the entry of whichever loaded record carries it, so one a
  // link names appears once such a record has loaded (ADR 0020).
  let drawn: DrawnImagery[] = [];
  let looking = false;
  const drawInstrumentImagery = (look = true) => {
    const listed = cesiumStore.instrumentImagery;
    // A link may name a layer twice.
    const wanted = [...new Set(listed)];
    const found = new Map<string, { imagery: DrawnImagery; label: string }>();
    if (wanted.length > 0) {
      for (const entry of cc.sats.catalog.entries) {
        for (const { drawn: imagery, instrument, label, merged } of readImageryList(entry.metadata.imagery)) {
          if (imagery !== undefined && wanted.includes(imagery.token) && !found.has(imagery.token)) {
            found.set(imagery.token, { imagery, label: merged ? label : `${entry.name} ${instrument} ${shortImageryLabel(label)}` });
          }
        }
      }
    }
    const known = wanted.filter((token) => found.has(token));
    const { catalog } = cc.sats;
    // As for a `sats=` name the catalog lacks: its record may be in a group the route leaves
    // out. A group that failed is asked again at the next change, not at once.
    if (look && !looking && known.length < wanted.length && !catalog.allLoaded) {
      looking = true;
      void catalog.ensureAll().then(() => {
        looking = false;
        drawInstrumentImagery(false);
      });
    }
    // With every group loaded, a name no record carries as a layer the globe draws is
    // mistyped or gone from the manifest: it leaves the list, and with it the url.
    const kept = catalog.allLoaded ? known : wanted;
    if (kept.length !== listed.length) {
      cesiumStore.instrumentImagery = kept;
    }
    const next = known.map((token) => found.get(token)!.imagery);
    // The catalog changes with every group that loads; the layers only when their entries do.
    if (!sameValue(next, drawn)) {
      drawn = next;
      cc.instrumentImagery = next;
    }
    const labels = Object.fromEntries([...found].map(([token, { label }]) => [token, label]));
    if (!sameValue(labels, cesiumStore.instrumentImageryLabels)) {
      cesiumStore.instrumentImageryLabels = labels;
    }
  };
  watch(
    () => cesiumStore.instrumentImagery,
    () => drawInstrumentImagery(),
    { deep: true, immediate: true },
  );

  // The catalog (~10k entries) is not reactive; the revision counter is.
  cc.sats.onCatalogChange(() => {
    satStore.catalogRevision += 1;
    drawInstrumentImagery();
  });

  // Immediate, so the stored custom satellites are in the catalog before the route's groups
  // load: a `sats=` name the catalog lacks loads every group to look for it. Sync, so one just
  // added can be selected at once.
  watch(
    () => customStore.records,
    (records) => {
      cc.sats.setCustomRecords(records);
    },
    { immediate: true, flush: "sync" },
  );
}
