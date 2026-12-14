import { defineStore } from "pinia";
import { computed, ref } from "vue";

import { layerProvider } from "@/config/layers";
import {
  BENCHMARK_MODES,
  type BenchmarkMode,
  FPS_PANELS,
  FRAME_RATES,
  type FpsPanel,
  type FrameRate,
  MSAA_RATES,
  PIXEL_RATIO_RANGE,
  currentDevicePixelRatio,
  defaultMsaaRate,
} from "@/config/rendering";
import { BUILTIN_STAR_MAP, STAR_MAPS } from "@/config/starMaps";
import { SURFACE_MODELS } from "@/config/surfaceModels";
import { CAMERA_MODES, SCENE_MODES, SKY_MODE } from "@/config/viewModes";
import { baseLayerNames, imageryProviderNames, terrainProviderNames } from "@/modules/CesiumLayerProviders";
import { sameValue } from "@/modules/util/equality";
import { boolean, enumString, layerList, plainString, ratioOrNative, replayLabel, stringList, timestamp, toMinuteIso } from "@/modules/util/urlCodec";
import { UNSEEN_MODES, type UnseenMode } from "@/modules/util/visibility";

export const useCesiumStore = defineStore(
  "cesium",
  () => {
    const terrainProvider = ref("None");
    /** What a selection implies is derived in surfaceEffects, not stored. */
    const surfaceModel = ref("None");
    const starMap = ref<string>(BUILTIN_STAR_MAP);
    const sceneMode = ref("3D");
    /** In the sky view, what to do with the satellites that cannot be seen. */
    const unseen = ref<UnseenMode>("dim");
    const cameraMode = ref("Fixed");
    /** `native` is the display's own ratio. */
    const pixelRatio = ref<string>("native");
    /**
     * The default is read once, so moving to another monitor cannot overwrite the user's choice.
     */
    const msaa = ref<string>(defaultMsaaRate(currentDevicePixelRatio()));
    /** Frames a second at most; 60, as on iOS, spares the battery. */
    const frameRate = ref<FrameRate>("60");
    const background = ref(true);
    /** The performance panel: closed, compact or expanded to its graph; `fps` in the link, which bookmarks leave out. */
    const fpsPanel = ref<FpsPanel>("false");
    /** Whether the performance panel shows, compact or expanded. */
    const showFps = computed({
      get: () => fpsPanel.value !== "false",
      set: (show: boolean) => {
        fpsPanel.value = show ? (fpsPanel.value === "false" ? "true" : fpsPanel.value) : "false";
      },
    });
    const pickMode = ref(false);
    /**
     * Matches createViewer. Held here because the scene property is not reactive. Not URL-synced.
     */
    const requestRenderMode = ref(true);
    /** The benchmark panel (src/modules/benchmark). */
    const benchmarkMode = ref<BenchmarkMode>("false");
    const showBenchmark = computed({
      get: () => benchmarkMode.value !== "false",
      set: (show: boolean) => {
        benchmarkMode.value = show ? (benchmarkMode.value === "false" ? "true" : benchmarkMode.value) : "false";
      },
    });
    /** The scene ids a `bench=run` or `send` link measures, without the drift repeat; empty runs them all. */
    const benchmarkScenes = ref<string[]>([]);

    // Read-only, so setLayers enforces "at most one base layer".
    const activeLayers = ref<string[]>(["NaturalEarth"]);
    const layers = computed(() => activeLayers.value);

    // null is live; a value is pinned. Read-only so the minute rounding cannot be skipped (CONTEXT.md).
    const pinnedTime = ref<string | null>(null);
    const time = computed(() => pinnedTime.value);

    function setTime(value: string | null): void {
      const next = value === null ? null : (toMinuteIso(value) ?? null);
      if (next !== pinnedTime.value) {
        pinnedTime.value = next;
      }
    }

    const bases = new Set(baseLayerNames());
    // By provider, so `ArcGis_0.5` is a basemap too.
    const isBase = (layer: string): boolean => bases.has(layerProvider(layer) ?? "");

    /** Drops unknown providers; the last base layer wins. List order is z-order. */
    function setLayers(next: readonly string[]): void {
      const known = new Set(imageryProviderNames());
      // An unusable opacity is dropped too: it would reach Cesium as NaN.
      const valid = next.filter((layer) => {
        const provider = layerProvider(layer);
        return provider !== undefined && known.has(provider);
      });
      const lastBase = valid.reduce((last, layer, index) => (isBase(layer) ? index : last), -1);
      const resolved = valid.filter((layer, index) => !isBase(layer) || index === lastBase);

      if (!sameValue(resolved, activeLayers.value)) {
        activeLayers.value = resolved;
      }
    }

    /** The basemap in the stack, by provider name, or "" when a url left none. */
    const baseLayer = computed(() => {
      const token = activeLayers.value.find(isBase);
      return token === undefined ? "" : (layerProvider(token) ?? "");
    });

    /** By provider, so an overlay with an opacity matches. */
    function hasOverlay(name: string): boolean {
      return activeLayers.value.some((token) => layerProvider(token) === name);
    }

    /** The basemap goes first, under the overlays, replacing the old one and its opacity. */
    function setBaseLayer(name: string): void {
      setLayers([name, ...activeLayers.value.filter((token) => !isBase(token))]);
    }

    /**
     * A panel's way into the sky view, with the terrain on, as the horizon is the
     * view's point; a terrain already chosen stays, as does one turned off in the
     * view. A link keeps its own.
     */
    function enterSkyView(): void {
      if (sceneMode.value !== SKY_MODE && terrainProvider.value === "None") {
        terrainProvider.value = "ReEarth";
      }
      sceneMode.value = SKY_MODE;
    }

    /** An overlay goes last, over the others. */
    function toggleOverlay(name: string, enabled: boolean): void {
      const without = activeLayers.value.filter((token) => layerProvider(token) !== name);
      setLayers(enabled ? [...without, name] : without);
    }

    /**
     * The instrument imagery drawn on the globe, each as `provider:layer` (ADR 0020). An
     * open vocabulary: a layer is drawn once a loaded record carries its entry.
     */
    const instrumentImagery = ref<string[]>([]);
    /** What the Map panel calls each layer that is drawn, as it names a listed one: "GOES 19 · GeoColor". Not URL-synced. */
    const instrumentImageryLabels = ref<Record<string, string>>({});

    /** The last one shown goes over the others. */
    function toggleInstrumentImagery(token: string, shown: boolean): void {
      const without = instrumentImagery.value.filter((entry) => entry !== token);
      instrumentImagery.value = shown ? [...without, token] : without;
    }

    /** The ground station whose overpasses the replay bar steps through, by name; empty with no replay on (ADR 0023). */
    const replayStation = ref("");
    /** The replay's granule layer, which may have other layers above it. */
    const replayLayer = ref("");

    return {
      layers,
      setLayers,
      baseLayer,
      hasOverlay,
      setBaseLayer,
      toggleOverlay,
      instrumentImagery,
      instrumentImageryLabels,
      toggleInstrumentImagery,
      replayStation,
      replayLayer,
      time,
      setTime,
      terrainProvider,
      surfaceModel,
      starMap,
      sceneMode,
      enterSkyView,
      unseen,
      cameraMode,
      pixelRatio,
      msaa,
      frameRate,
      background,
      fpsPanel,
      showFps,
      pickMode,
      benchmarkMode,
      showBenchmark,
      benchmarkScenes,
      requestRenderMode,
    };
  },
  {
    // Wire format: docs/adr/0001-url-parameter-specification.md.
    urlsync: {
      config: [
        { name: "layers", url: "layers", kind: layerList(imageryProviderNames) },
        { name: "instrumentImagery", url: "imagery", kind: stringList() },
        { name: "replayStation", url: "replay", kind: replayLabel() },
        { name: "replayLayer", url: "replaylayer", kind: plainString() },
        { name: "terrainProvider", url: "terrain", kind: enumString(terrainProviderNames()) },
        { name: "surfaceModel", url: "surface", kind: enumString(SURFACE_MODELS) },
        { name: "starMap", url: "stars", kind: enumString([...STAR_MAPS]) },
        { name: "sceneMode", url: "scene", kind: enumString(SCENE_MODES) },
        { name: "unseen", url: "unseen", kind: enumString([...UNSEEN_MODES]) },
        { name: "cameraMode", url: "camera", kind: enumString(CAMERA_MODES) },
        { name: "pixelRatio", url: "pixelratio", kind: ratioOrNative(...PIXEL_RATIO_RANGE) },
        { name: "msaa", url: "msaa", kind: enumString([...MSAA_RATES]) },
        { name: "frameRate", url: "framerate", kind: enumString([...FRAME_RATES]) },
        { name: "fpsPanel", url: "fps", kind: enumString(FPS_PANELS) },
        { name: "benchmarkMode", url: "bench", kind: enumString(BENCHMARK_MODES) },
        { name: "benchmarkScenes", url: "benchscenes", kind: stringList() },
        { name: "background", url: "bg", kind: boolean() },
        { name: "time", url: "time", kind: timestamp() },
      ],
      // Only the guarded keys are named; everything else is a plain ref.
      apply(store, patch) {
        const { layers, time, ...free } = patch;
        Object.assign(store, free);
        store.setLayers(layers as string[]);
        store.setTime(time as string | null);
      },
    },
  },
);
