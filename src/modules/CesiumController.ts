import { type Cartesian2, Cartesian3, Cartographic, Color, JulianDate, Math as CesiumMath, Matrix4, PerspectiveFrustum, TimeInterval, defined } from "@cesium/core";
import {
  type CesiumWidget,
  Credit,
  ImageryLayer,
  type ImageryProvider,
  KeyboardEventModifier,
  Resource,
  type Scene,
  sampleTerrainMostDetailed,
  SceneMode,
  ScreenSpaceEventHandler,
  ScreenSpaceEventType,
  SkyBox,
  type TerrainProvider,
  Transforms,
} from "@cesium/engine";
import type { Viewer } from "@cesium/widgets";
import dayjs from "dayjs";
import utc from "dayjs/plugin/utc";

import { usePostHog } from "@/composables/usePostHog";
import { defaultViewDistance } from "@/config/defaultView";
import { type DrawnImagery, granuleLayerOwner, isGranuleLayer, type TiledImagery } from "@/config/instrumentImagery";
import { parseLayer } from "@/config/layers";
import { TOUCH_HOLD_MS } from "@/config/layout";
import { type FrameRate, frameIntervalFor, msaaSamplesFor, resolutionScaleFor } from "@/config/rendering";
import { type StarMapSources, starMapSources } from "@/config/starMaps";
import { DeviceDetect } from "@/modules/util/DeviceDetect";
import { smootherstep } from "@/modules/util/easing";
import { FrameCap, type RenderLoop, startRenderLoop } from "@/modules/util/frameCap";
import { Suppressible } from "@/modules/util/Suppressible";

import { type ImageryProviderEntry, imageryProviders, type TerrainProviderEntry, terrainProviders } from "./CesiumLayerProviders";
import { BATCHED_COMPONENTS } from "./componentKinds";
import { eumetViewFrames } from "./EumetViewImagery";
import { type Frame, type FramedImagery, type FrameSource, type ImageryContext, showFramedImagery, trackRequests } from "./FramedImagery";
import { geoMosaicFrames } from "./GeoMosaicImagery";
import { gibsFrames } from "./GibsImagery";
import { showGranuleImagery } from "./GranuleImagery";
import { granuleLayer } from "./GranuleLayers";
import type { ReplayPlan } from "./overpassReplay";
import { RenderPacer } from "./renderPacing";
import { BroadcastCamera, REPLAY_SWING_S, type ReplayCamera } from "./ReplayCamera";
import type { SatelliteComponentCollection } from "./SatelliteComponentCollection";
import { cesiumSceneMode, type ScanPlane, scanPlane } from "./satelliteGraphics";
import { SatelliteManager } from "./SatelliteManager";
import type { Observer } from "./skyGeometry";
import { SkyInteraction } from "./SkyInteraction";
import { SkyView } from "./SkyView";
import { SurfaceModel } from "./SurfaceModel";
import { type CameraPose, cancelPendingTrack, currentView, trackWhenReady } from "./trackFlight";

dayjs.extend(utc);

/** Where the globe menu opens, in canvas pixels, and what it opens on: a station's pin, or a place on the ground. */
export type GlobeMenuPlace = { x: number; y: number } & ({ station: number } | { lat: number; lon: number });

/** As much of Cesium's private `OIT` as is used here. */
type OrderIndependentTranslucency = { isSupported(): boolean };

/** One thing on the globe, which has a Cesium layer only once its imagery does: its upper one, where it has two. */
type Shown = Pick<FramedImagery<ImageryLayer>, "top">;

/** Instrument imagery on the globe; aborting its lifetime takes it off. */
type Instrument = Shown & { drawn: DrawnImagery; lifetime: AbortController };

/** A layer of each imagery provider the globe draws, frame by frame. */
const FRAMES: Record<TiledImagery["provider"], (imagery: TiledImagery) => FrameSource<ImageryProvider>> = {
  gibs: ({ layer, maxLevel, format, daily }) => gibsFrames({ layer, maximumLevel: maxLevel, format, daily }),
  eumetview: ({ layer, maxLevel, format }) => eumetViewFrames({ layer, maximumLevel: maxLevel, format }),
  // The georing mosaic has one layer, and its file says how deep it goes.
  georing: () => geoMosaicFrames(),
};

/** A service's frames as Cesium layers that say when their tiles have arrived. */
function layerFrames(source: FrameSource<ImageryProvider>): FrameSource<Frame<ImageryLayer>> {
  return {
    ...source,
    show: (frame) => {
      const provider = source.show(frame);
      return { layer: new ImageryLayer(provider), loaded: trackRequests(provider) };
    },
  };
}

function sameDrawn(a: DrawnImagery, b: DrawnImagery): boolean {
  const keys = new Set([...Object.keys(a), ...Object.keys(b)] as (keyof DrawnImagery)[]);
  // `granules` and `pictures` are read afresh from each record.
  return [...keys].every((key) => JSON.stringify(a[key]) === JSON.stringify(b[key]));
}

/** Wall milliseconds between looks for the satellite a granule layer follows. */
const FOLLOW_LOOKUP_MS = 1000;

/** What a granule layer draws its satellite with while it is on. */
const SCAN_COMPONENT = "Ground track fan";

/** Metres. A NOAA-20 swath, 3,000 km wide, fills the view from here without the limb in it. */
const REPLAY_HEIGHT_M = 5_000_000;

/**
 * Degrees. A little north, so Europe clears the limb without cutting off the southern hemisphere.
 */
const DEFAULT_VIEW_LON = 15;
const DEFAULT_VIEW_LAT = 25;

/**
 * A failed tile gives a `RequestErrorEvent` with no message or stack, which error
 * tracking files under a minified name per release. Wrap it, keeping it as `cause`.
 */
export function reportableError(error: unknown, title: string, message?: string): Error {
  if (error instanceof Error) {
    return error;
  }
  const detail = [title, message].filter(Boolean).join(" — ");
  return new Error(`Cesium: ${detail || "render error"}`, { cause: error });
}

/**
 * Cesium's `_canRender` reads the canvas CSS box, so it misses a drawing buffer
 * withdrawn on context loss; `GlobeDepth` then throws on a zero-width texture.
 * A skipped frame still ticks the clock, as Cesium does when `_canRender` is false.
 */
export function skipUnsizedFrames(widget: CesiumWidget): void {
  const { scene, clock } = widget;
  const proxied = widget.render;
  widget.render = function guardedRender(this: unknown) {
    if (scene.drawingBufferWidth === 0 || scene.drawingBufferHeight === 0) {
      clock.tick();
      return;
    }
    proxied.apply(this, []);
  };
}

/**
 * Picks nothing without a drawing buffer, where Cesium's pick frustum throws. A tap
 * still arrives then, and the Viewer's own click and double-click handlers pick too.
 */
export function skipUnsizedPicks(scene: Scene): void {
  const proxied = scene.pick;
  scene.pick = function guardedPick(this: Scene, ...args: Parameters<Scene["pick"]>) {
    if (scene.drawingBufferWidth === 0 || scene.drawingBufferHeight === 0) {
      return undefined;
    }
    return proxied.apply(this, args);
  };
}

export class CesiumController {
  viewer: Viewer;

  sats!: SatelliteManager;

  /** Sets how far simulation time may run between renders on demand. */
  renderPacer!: RenderPacer;

  /** The frame rate chosen, which the render loop draws at. */
  readonly frameCap = new FrameCap();

  /** Draws the frames, at the rate `frameCap` allows. */
  readonly renderLoop: RenderLoop;

  skyView!: SkyView;

  /** An overpass replay's camera from beyond the station (ADR 0023). */
  readonly #broadcast: BroadcastCamera;

  /** Where the camera was when the replay on started, which its end goes back to. */
  #viewBeforeReplay: CameraPose | undefined;

  skyInteraction!: SkyInteraction;

  surface!: SurfaceModel;

  #removeCameraTrackEci: (() => void) | undefined;

  // What is on the globe, bottom first: the Map panel's layers up to its last basemap,
  // the instrument imagery (ADR 0020), the Map panel's other layers.
  #basemaps: Shown[] = [];
  #instruments: Instrument[] = [];
  #overlays: Shown[] = [];
  /** By satellite, the granule layers following its scan line, which keep its ground track fan on. */
  #scanHolds = new Map<SatelliteComponentCollection, number>();

  /** "Fixed" or "Inertial". The sky view suppresses it with "Fixed". */
  readonly #camera: Suppressible<string>;

  /** A surface model can suppress it (ADR 0005). */
  readonly #terrain: Suppressible<string>;

  /** Reports a selection once, not on every view-mode re-apply. */
  #selectedSurfaceModel: string | undefined;

  /** The `applyStarMap` call that started last wins, not the one whose faces arrive last. */
  #starMapGeneration = 0;

  /** Set by `keepSelectionOnEmptyClick` for the click being released. */
  #keepSelection = false;

  /** While set, a click on the globe is a pick (`onGlobePick`), not only a selection. */
  #pickMode = false;

  #onGlobePick: (lat: number, lon: number) => void = () => {};

  #onGlobeMenu: (place: GlobeMenuPlace) => void = () => {};

  /** The view's own instance, kept while `orderIndependentTranslucency` is off. */
  readonly #oit: OrderIndependentTranslucency | undefined;

  #onSurfaceFailure: (name: string, error: unknown) => void = () => {};
  #onTerrainFailure: (name: string, error: unknown) => void = () => {};

  constructor(viewer: Viewer) {
    this.#preloadReferenceFrameData();

    this.viewer = viewer;
    this.#oit = this.#view.oit;
    this.orderIndependentTranslucency = false;
    this.setDefaultView();

    this.#camera = new Suppressible<string>("Fixed", (mode) => this.#applyCameraMode(mode));
    this.#terrain = new Suppressible<string>("None", (name, isCurrent) => this.#applyTerrain(name, isCurrent));

    this.#createInputHandler();
    this.#addErrorHandler();
    skipUnsizedFrames(this.viewer.cesiumWidget);
    this.renderLoop = startRenderLoop(this.viewer.cesiumWidget, this.frameCap);
    skipUnsizedPicks(this.viewer.scene);

    this.sats = new SatelliteManager(this.viewer, { recordedSwathShown: (name) => this.#recordedSwathShown(name) });
    this.#broadcast = new BroadcastCamera(this.viewer);
    this.renderPacer = new RenderPacer(this.viewer.scene, {
      satellites: () => this.sats.activeSatellites,
      components: () => this.sats.enabledComponents,
      multiplier: () => this.viewer.clock.multiplier,
    });

    // The satellites' labels, which live in `viewer.entities`' cluster.
    this.skyView = new SkyView(this.viewer.scene, () => this.viewer.dataSourceDisplay.defaultDataSource.clustering._labelCollection);
    this.skyInteraction = new SkyInteraction({
      scene: this.viewer.scene,
      skyView: this.skyView,
      sats: this.sats,
      viewerInputs: this.viewer.screenSpaceEventHandler,
      onSelect: (entity) => {
        this.viewer.selectedEntity = entity;
      },
    });

    this.surface = new SurfaceModel({
      scene: this.viewer.scene,
      setTerrainOverride: (name) => (name === undefined ? this.#terrain.release() : this.#terrain.suppress(name)),
      skyLanded: () => this.skyView.settled,
      onFailure: (name, error) => this.#onSurfaceFailure(name, error),
    });

    this.skyView.setGroundHeightSource((observer) => this.#observerGroundHeight(observer));
    // The photorealistic mesh is withheld until the descent lands, and only its showing
    // makes it the ground: re-measured only on a change of model, the eye stayed at the
    // ellipsoid, 559 m inside the mesh in Munich.
    this.surface.onChange(() => this.skyView.remeasureGround());

    if (!DeviceDetect.inIframe()) {
      this.viewer.creditDisplay.addStaticCredit(new Credit(`<a href="/data/privacy.html" target="_blank"><u>Privacy</u></a>`, true));
    }
    this.viewer.creditDisplay.addStaticCredit(new Credit(`Satellite TLE data provided by <a href="https://celestrak.org/NORAD/elements/" target="_blank"><u>Celestrak</u></a>`));
  }

  /**
   * Frames the whole globe at any aspect ratio. Not `Camera.DEFAULT_VIEW_RECTANGLE`:
   * a rectangle lands at 12,700 km on a phone and clips the globe there.
   */
  setDefaultView(): void {
    const destination = this.#defaultViewDestination();
    if (destination) {
      this.viewer.camera.setView({ destination });
    }
  }

  /**
   * Flies back to the default view, letting go of what is followed: the corner's Home
   * view, as the native app's. Untracked first, so this flight replaces the one back to
   * where tracking began. The flat projections have no such view, and take Cesium's home.
   */
  flyHome(): void {
    this.viewer.trackedEntity = undefined;
    const { camera, mode } = this.viewer.scene;
    const duration = DeviceDetect.prefersReducedMotion() ? 0 : undefined;
    const destination = mode === SceneMode.SCENE3D ? this.#defaultViewDestination() : undefined;
    if (destination) {
      camera.flyTo({ destination, duration, easingFunction: smootherstep });
    } else {
      camera.flyHome(duration);
    }
  }

  /** Undefined before the frustum has a field of view. */
  #defaultViewDestination(): Cartesian3 | undefined {
    const { camera, canvas, globe } = this.viewer.scene;
    if (!(camera.frustum instanceof PerspectiveFrustum) || camera.frustum.fov === undefined) {
      return undefined;
    }
    const aspectRatio = canvas.clientHeight > 0 ? canvas.clientWidth / canvas.clientHeight : 1;
    // The equatorial radius, because that is the widest the disc can be.
    const radius = globe.ellipsoid.maximumRadius;
    const height = defaultViewDistance(camera.frustum.fov, aspectRatio, radius) - radius;
    return Cartesian3.fromDegrees(DEFAULT_VIEW_LON, DEFAULT_VIEW_LAT, height);
  }

  #preloadReferenceFrameData(): void {
    const timeInterval = new TimeInterval({
      start: JulianDate.addDays(JulianDate.now(), -60, new JulianDate()),
      stop: JulianDate.addDays(JulianDate.now(), 120, new JulianDate()),
    });
    Transforms.preloadIcrfFixed(timeInterval).then(() => {
      console.log("Reference frame data loaded");
    });
  }

  /** The instrument imagery stays as it is, under the overlays and over the basemap. */
  set imageryLayers(newLayerNames: string[]) {
    for (const { top } of [...this.#basemaps, ...this.#overlays]) {
      if (top) {
        this.viewer.scene.imageryLayers.remove(top);
      }
    }
    const overlaysFrom = newLayerNames.findLastIndex((name) => imageryProviders[parseLayer(name)!.provider]?.base === true) + 1;
    const show = (names: string[], below: () => readonly Shown[]): Shown[] => {
      const group: Shown[] = [];
      names.forEach((name, index) =>
        group.push(
          this.#showMapLayer(
            name,
            this.#over(() => [...below(), ...group.slice(0, index)]),
          ),
        ),
      );
      return group;
    };
    this.#basemaps = show(newLayerNames.slice(0, overlaysFrom), () => []);
    this.#overlays = show(newLayerNames.slice(overlaysFrom), () => [...this.#basemaps, ...this.#instruments]);
    // Providers resolve asynchronously, so without this render-on-demand never tiles
    // the new layer and the globe stays blank.
    this.viewer.scene.requestRender();
  }

  /**
   * Over the basemap and under the overlays, the last one on top. The Map panel's
   * layers stay as they are, and so does a layer that was drawn already and keeps its
   * place among those that were: showing one more reloads nothing.
   */
  set instrumentImagery(imagery: readonly DrawnImagery[]) {
    const before = this.#instruments;
    let from = 0;
    const next = imagery.map((drawn) => {
      const at = before.findIndex((instrument, index) => index >= from && sameDrawn(instrument.drawn, drawn));
      from = at === -1 ? from : at + 1;
      return before[at] ?? drawn;
    });
    for (const instrument of before) {
      if (!next.includes(instrument)) {
        instrument.lifetime.abort();
      }
    }
    this.#instruments = [];
    for (const item of next) {
      this.#instruments.push("lifetime" in item ? item : this.#showInstrument(item));
    }
    this.#reframeTracked();
    this.viewer.scene.requestRender();
  }

  /**
   * Tracks the tracked satellite again where its recorded swath came on or went off, as
   * EntityView reads the framing only when tracking starts: into the chase, or out of it.
   */
  #reframeTracked(): void {
    const name = this.sats.trackedSatellite;
    const sat = name ? this.sats.getSatellite(name) : undefined;
    if (sat !== undefined && !this.skyView.active && sat.chasing !== this.#recordedSwathShown(name)) {
      sat.track(!DeviceDetect.prefersReducedMotion());
    }
  }

  /** Each is a layer a frame (FramedImagery.ts) or a layer a granule (GranuleImagery.ts), so its layers come and go as the clock moves. */
  #showInstrument(drawn: DrawnImagery): Instrument {
    const lifetime = new AbortController();
    // Its place among the others by the time it has a layer: they come and go meanwhile.
    const below = () => [
      ...this.#basemaps,
      ...this.#instruments.slice(
        0,
        Math.max(
          0,
          this.#instruments.findIndex((instrument) => instrument.drawn === drawn),
        ),
      ),
    ];
    const context = this.#imageryContext(lifetime.signal);
    let shown: Shown;
    if (isGranuleLayer(drawn)) {
      const follow = {
        scan: this.#scanOf(drawn.token, lifetime.signal),
        clock: this.viewer.clock,
        scene: this.viewer.scene,
        credits: this.viewer.creditDisplay,
        signal: lifetime.signal,
      };
      const { source, outlines } = granuleLayer(drawn, this.viewer.scene.groundPrimitives, follow);
      shown = showGranuleImagery(source, this.viewer.scene.imageryLayers, outlines, this.#over(below), context);
    } else {
      shown = showFramedImagery(layerFrames(FRAMES[drawn.provider](drawn)), this.viewer.scene.imageryLayers, this.#over(below), context);
    }
    return {
      drawn,
      lifetime,
      get top() {
        return shown.top;
      },
    };
  }

  /** One of the Map panel's layers, put at `position()` once it has a layer. */
  #showMapLayer(name: string, position: () => number): Shown {
    const { provider, alpha } = parseLayer(name)!;
    const entry = imageryProviders[provider] as ImageryProviderEntry;
    const layers = this.viewer.scene.imageryLayers;
    const top = ImageryLayer.fromProviderAsync(Promise.resolve(entry.create()), {});
    top.alpha = alpha ?? entry.alpha;
    layers.add(top, position());
    return { top };
  }

  /**
   * Where a layer goes to lie over `below`, bottom first: over the nearest of them
   * that has a layer yet. A layer that follows the clock has none until its service
   * has listed its frames, and the lists arrive in any order.
   */
  #over(below: () => readonly Shown[]): () => number {
    return () => {
      const under = below().findLast((shown) => shown.top !== undefined);
      return under ? this.viewer.scene.imageryLayers.indexOf(under.top!) + 1 : 0;
    };
  }

  /**
   * The scan plane of the satellite whose own layer `token` is, while it is drawn (ADR 0023);
   * a composite's follows none. Until `signal` aborts, that satellite shows its ground track
   * fan whether or not the component is on.
   */
  #scanOf(token: string, signal: AbortSignal): (time: JulianDate) => ScanPlane | undefined {
    let sat: SatelliteComponentCollection | undefined;
    let lookedAt = Number.NEGATIVE_INFINITY;
    const next = new JulianDate();
    const holds = this.#scanHolds;
    const hold = (on: SatelliteComponentCollection | undefined) => {
      if (on !== undefined) holds.set(on, (holds.get(on) ?? 0) + 1);
    };
    // Off only when no other granule layer of the satellite still follows it.
    const release = (from: SatelliteComponentCollection | undefined) => {
      if (from === undefined) return;
      const left = (holds.get(from) ?? 1) - 1;
      if (left > 0) {
        holds.set(from, left);
        return;
      }
      holds.delete(from);
      if (!this.sats.enabledComponents.includes(SCAN_COMPONENT)) {
        from.disableComponent(SCAN_COMPONENT);
      }
    };
    signal.addEventListener("abort", () => release(sat), { once: true });
    return (time) => {
      if (Date.now() - lookedAt >= FOLLOW_LOOKUP_MS && !signal.aborted) {
        lookedAt = Date.now();
        const owner = granuleLayerOwner(this.sats.catalog.entries, token);
        const found = owner && this.sats.getSatellite(owner.entry.name);
        if (found !== sat) {
          release(sat);
          hold(found);
        }
        sat = found;
        // A no-op where it is drawn; brings it back to a satellite rebuilt, or after the component is switched off.
        sat?.enableComponent(SCAN_COMPONENT);
      }
      // The fill's shader reads Earth-fixed positions, which only 3D's depth gives.
      const trajectory = this.viewer.scene.mode === SceneMode.SCENE3D ? sat?.props.trajectory : undefined;
      return trajectory && scanPlane(trajectory.position(time), trajectory.position(JulianDate.addSeconds(time, 1, next)));
    };
  }

  #imageryContext(signal: AbortSignal): ImageryContext {
    return {
      clock: this.viewer.clock,
      requestRender: () => this.viewer.scene.requestRender(),
      tilesLoaded: () => this.viewer.scene.globe.tilesLoaded,
      signal,
    };
  }

  set terrainProvider(terrainProviderName: string) {
    this.#terrain.choose(terrainProviderName);
  }

  /**
   * No "already applied" short-circuit. One that marked the name before the await
   * made a terrain host that hangs impossible to select again.
   */
  async #applyTerrain(name: string, isCurrent: () => boolean): Promise<void> {
    try {
      const provider = await (terrainProviders[name] as TerrainProviderEntry).create();
      if (!isCurrent()) {
        return;
      }
      // Measured before the swap, or the sky view's eye sits under the new ground for a beat.
      const observer = this.skyView.active ? this.skyView.observer : undefined;
      const groundHeight = observer ? await this.#terrainHeightAt(provider, observer) : undefined;
      if (!isCurrent()) {
        return;
      }
      this.viewer.terrainProvider = provider;
      if (groundHeight !== undefined) {
        this.skyView.setGroundHeight(groundHeight);
        // That height is the terrain's and discards a measurement in flight, such as the
        // roof under OSM Buildings, which brings World Terrain with it.
        if (this.surface.active) {
          this.skyView.remeasureGround();
        }
      }
    } catch (error) {
      // The previous terrain stays.
      console.error(`Terrain provider ${name} failed to load`, error);
      if (isCurrent()) {
        this.#onTerrainFailure(name, error);
      }
    }
  }

  /**
   * Measured rather than read off `globe.getHeight`, which answers from whatever
   * tile has loaded, so the eye would jump as terrain streams.
   */
  async #observerGroundHeight(observer: Observer): Promise<number | undefined> {
    // Where the tileset has nothing, a street under OSM Buildings, the terrain answers.
    const surface = this.surface.active ? await this.surface.surfaceHeight(observer) : undefined;
    return surface ?? this.#terrainHeightAt(this.viewer.terrainProvider, observer);
  }

  /** The ellipsoid provider has no `availability`, and its height is 0 everywhere. */
  async #terrainHeightAt(provider: TerrainProvider, observer: Observer): Promise<number | undefined> {
    if (!provider.availability) {
      return 0;
    }
    try {
      const [sample] = await sampleTerrainMostDetailed(provider, [Cartographic.fromDegrees(observer.lon, observer.lat)]);
      return sample?.height;
    } catch (error) {
      console.warn("Could not sample the terrain under the observer", error);
      return undefined;
    }
  }

  async applySurfaceModel(surfaceModel: string, viewMode: string): Promise<void> {
    // On selection, not on load, with the view mode, so failed or inapplicable choices show up too.
    if (surfaceModel !== this.#selectedSurfaceModel) {
      this.#selectedSurfaceModel = surfaceModel;
      if (surfaceModel !== "None") {
        usePostHog().posthog.capture("surface_model_selected", { surface_model: surfaceModel, view_mode: viewMode });
      }
    }

    await this.surface.apply(surfaceModel, viewMode);
  }

  /** Only modes naming a Cesium `SceneMode`; sceneSync drives "Sky". */
  morphTo(sceneMode: string): void {
    const target = cesiumSceneMode(sceneMode);
    if (target === undefined) {
      console.error(`Unknown scene mode ${sceneMode}`);
      return;
    }

    // Cesium raises no `morphComplete` here, so suppressing would hide the batched
    // components for good (3D -> Sky -> 3D asks for the mode already in force).
    if (this.viewer.scene.mode === target) {
      return;
    }

    const morph = (): void =>
      this.sats.keepTrackThroughMorph(() => {
        if (target === SceneMode.SCENE3D) {
          this.viewer.scene.morphTo3D();
        } else if (target === SceneMode.SCENE2D) {
          this.viewer.scene.morphTo2D();
        } else {
          this.viewer.scene.morphToColumbusView();
        }
      });

    // Cesium completes a running morph before starting another. Completing it here releases
    // what that morph suppressed, so this one suppresses it again and owns the release.
    if (this.viewer.scene.mode === SceneMode.MORPHING) {
      this.viewer.scene.completeMorph();
    }

    // In every direction, including back to 3D: outside 3D each batched component falls
    // back to per-entity paths, and only re-creation on release switches it back
    // (342 ms a frame vs 1.24 ms batched).
    const suppressed = BATCHED_COMPONENTS.filter((name) => this.sats.suppressComponent(name));
    if (suppressed.length > 0) {
      const release = (): void => {
        suppressed.forEach((name) => this.sats.releaseComponent(name));
        this.viewer.scene.morphComplete.removeEventListener(release);
      };
      this.viewer.scene.morphComplete.addEventListener(release);
      morph();
      // Cesium refuses some morphs (mid-morph, notably) and then raises no completion.
      if (this.viewer.scene.mode !== SceneMode.MORPHING) {
        release();
      }
    } else {
      morph();
    }
  }

  set cameraMode(cameraMode: string) {
    this.#camera.choose(cameraMode);
  }

  /** The sky view drives the camera, and inertial tracking re-parents it every frame. */
  suppressCameraMode(): void {
    this.#broadcast.stop();
    this.#camera.suppress("Fixed");
  }

  releaseCameraMode(): void {
    this.#camera.release();
  }

  #applyCameraMode(mode: string): void {
    const trackEci = mode === "Inertial";
    // Cesium's Event registers the same listener twice, so track the removal callback.
    if (trackEci && !this.#removeCameraTrackEci) {
      this.#removeCameraTrackEci = this.viewer.scene.postUpdate.addEventListener(this.cameraTrackEci);
    } else if (!trackEci && this.#removeCameraTrackEci) {
      this.#removeCameraTrackEci();
      this.#removeCameraTrackEci = undefined;
    }
  }

  cameraTrackEci(scene: Scene, time: JulianDate): void {
    if (scene.mode !== SceneMode.SCENE3D) {
      return;
    }

    const icrfToFixed = Transforms.computeIcrfToFixedMatrix(time);
    if (defined(icrfToFixed)) {
      const { camera } = scene;
      const offset = Cartesian3.clone(camera.position);
      const transform = Matrix4.fromRotationTranslation(icrfToFixed);
      camera.lookAtTransform(transform, offset);
    }
  }

  setTime(current: string | number | Date): void {
    this.viewer.clock.startTime = JulianDate.fromIso8601(dayjs.utc(current).subtract(12, "hour").toISOString());
    this.viewer.clock.stopTime = JulianDate.fromIso8601(dayjs.utc(current).add(7, "day").toISOString());
    this.viewer.clock.currentTime = JulianDate.fromIso8601(dayjs.utc(current).toISOString());
  }

  /**
   * Plays from `time` (epoch ms) at `multiplier`, the camera watching `satellite` pass over
   * `centre` as `camera` says: an overpass replay (ADR 0023). The sky view keeps its camera.
   */
  replay(plan: ReplayPlan, camera: ReplayCamera): void {
    this.setTime(plan.time);
    this.viewer.clockViewModel.multiplier = plan.multiplier;
    this.viewer.clockViewModel.shouldAnimate = true;
    this.aimReplay(plan, camera);
    this.viewer.scene.requestRender();
  }

  /**
   * Points the camera at a replay as `camera` says, at the clock as it is: from beyond the
   * station, which needs 3D and the satellite built, else straight down on it from
   * REPLAY_HEIGHT_M; or tracking the satellite, which chases its swath while the layer is on.
   */
  aimReplay({ satellite, centre }: Pick<ReplayPlan, "satellite" | "centre">, camera: ReplayCamera): void {
    this.#broadcast.stop();
    if (this.skyView.active) {
      return;
    }
    const swing = !DeviceDetect.prefersReducedMotion();
    if (camera === "tracking") {
      const sat = () => this.sats.getSatellite(satellite);
      // Tracked already, but from before its swath came on, it is tracked again to chase it.
      if (!sat()?.chasing) {
        trackWhenReady(
          this.viewer,
          this,
          () => this.#placed(satellite),
          () => sat()!.track(swing, REPLAY_SWING_S),
        );
      }
      return;
    }
    this.sats.cancelPendingTrack();
    this.viewer.trackedEntity = undefined;
    const nadir = () =>
      this.viewer.camera.flyTo({
        destination: Cartesian3.fromDegrees(centre.longitude, centre.latitude, REPLAY_HEIGHT_M),
        duration: swing ? REPLAY_SWING_S : 0,
        easingFunction: smootherstep,
      });
    if (camera === "nadir") {
      nadir();
      return;
    }
    const broadcast = () => {
      const sat = this.sats.getSatellite(satellite);
      if (sat === undefined || !this.#broadcast.start(sat.broadcastTarget(centre), { swing })) nadir();
    };
    // Anything tracked meanwhile drops the wait.
    trackWhenReady(this.viewer, this, () => this.#placed(satellite), broadcast);
  }

  /**
   * Whether the satellite named is drawn at the clock: one a replay has just turned on is
   * built a few frames later, and the samples of a time the clock has jumped to come after.
   */
  #placed(satellite: string): boolean {
    const sat = this.sats.getSatellite(satellite);
    const interval = sat?.defaultEntity && sat.props.trajectory.interval;
    return interval !== undefined && TimeInterval.contains(interval, this.viewer.clock.currentTime);
  }

  /** Keeps the view a replay starts from, for its end; one kept already stays, through the replay's steps. */
  keepViewBeforeReplay(): void {
    if (this.skyView.active) return;
    this.#viewBeforeReplay ??= currentView(this.viewer.camera);
  }

  /**
   * Ends a replay's camera: the broadcast stops, and with `returnView` tracking stops too and
   * the camera flies back to the view the replay started from. A replay opened from a link
   * started from none, so the camera stays.
   */
  endReplayCamera({ returnView }: { returnView: boolean }): void {
    cancelPendingTrack(this.viewer, this);
    this.#broadcast.stop();
    const view = this.#viewBeforeReplay;
    this.#viewBeforeReplay = undefined;
    if (!returnView || this.skyView.active) return;
    this.sats.cancelPendingTrack();
    // Untracked, the camera starts back to where tracking began; a view to return to replaces that flight.
    this.viewer.trackedEntity = undefined;
    if (view === undefined) return;
    const swing = !DeviceDetect.prefersReducedMotion();
    this.viewer.camera.flyTo({
      destination: view.destination,
      orientation: { direction: view.direction, up: view.up },
      duration: swing ? REPLAY_SWING_S : 0,
      easingFunction: smootherstep,
    });
  }

  /** Whether one of the satellite's own granule layers is on. */
  #recordedSwathShown(name: string): boolean {
    return this.#instruments.some(({ drawn }) => isGranuleLayer(drawn) && granuleLayerOwner(this.sats.catalog.entries, drawn.token)?.entry.name === name);
  }

  /**
   * Back to the present, playing at real time, with the window rebuilt around it.
   * Paused or at any other speed the clock would leave the present again.
   */
  goLive(): void {
    this.viewer.clockViewModel.multiplier = 1;
    this.viewer.clockViewModel.shouldAnimate = true;
    this.setTime(new Date());
    this.viewer.scene.requestRender();
  }

  #createInputHandler(): void {
    // On a miss the Viewer's click and double-click ask the imagery layers for features. None
    // serves any the app shows, and outside 3D Cesium's fall-through to `pickFromRay` throws.
    this.viewer.scene.imageryLayers.pickImageryLayerFeatures = () => undefined;

    // The Viewer's own click handler selects what a click hits and clears the selection on a miss.
    const viewerHandler = this.viewer.screenSpaceEventHandler;
    const select = viewerHandler.getInputAction(ScreenSpaceEventType.LEFT_CLICK) as (event: ScreenSpaceEventHandler.PositionedEvent) => void;
    viewerHandler.setInputAction((event: ScreenSpaceEventHandler.PositionedEvent) => {
      if (this.#keepSelection && !defined(this.viewer.scene.pick(event.position))) {
        return;
      }
      select(event);
    }, ScreenSpaceEventType.LEFT_CLICK);

    const handler = new ScreenSpaceEventHandler(this.viewer.scene.canvas);
    handler.setInputAction((event: ScreenSpaceEventHandler.PositionedEvent) => {
      if (this.#pickMode) {
        this.#pickGlobe(event);
      }
    }, ScreenSpaceEventType.LEFT_CLICK);

    // A click, not the browser's `contextmenu`, which macOS raises on the press and so
    // would open a menu at the start of every right-drag zoom. Control-click is macOS's right click,
    // and Cesium reports a touch held still as one.
    const openMenu = (event: ScreenSpaceEventHandler.PositionedEvent) => this.#openGlobeMenu(event);
    handler.setInputAction(openMenu, ScreenSpaceEventType.RIGHT_CLICK);
    handler.setInputAction(openMenu, ScreenSpaceEventType.LEFT_CLICK, KeyboardEventModifier.CTRL);
    this.viewer.scene.canvas.addEventListener("contextmenu", (event) => event.preventDefault());

    // Cesium times every handler's hold by one global, read as a touch starts, and a held touch is no
    // LEFT_CLICK in any of them: the globe menu's shorter hold only where it opens, so a slow tap elsewhere
    // still selects or places. Captured before the canvas's handlers; Firefox gets touch events.
    const cesiumHold = ScreenSpaceEventHandler.touchHoldDelayMilliseconds;
    const setHold = () => {
      ScreenSpaceEventHandler.touchHoldDelayMilliseconds = this.skyView.active || this.#pickMode ? cesiumHold : TOUCH_HOLD_MS;
    };
    this.viewer.container.addEventListener("pointerdown", setHold, { capture: true });
    this.viewer.container.addEventListener("touchstart", setHold, { capture: true, passive: true });
  }

  /** The canvas shows a crosshair, not a class on the page: Cesium's own widgets keep their cursors. */
  set pickMode(on: boolean) {
    this.#pickMode = on;
    this.viewer.scene.canvas.style.cursor = on ? "crosshair" : "";
  }

  /** A click in pick mode that hit the globe, in degrees. Do not truth-test: 0 is a valid coordinate. */
  onGlobePick(callback: (lat: number, lon: number) => void): void {
    this.#onGlobePick = callback;
  }

  /** A right click or a held finger on a station's pin or on the globe. Not in the sky view, whose ground is underfoot. */
  onGlobeMenu(callback: (place: GlobeMenuPlace) => void): void {
    this.#onGlobeMenu = callback;
  }

  /** A surface model's tileset failed to load; the scene has already dropped it. */
  onSurfaceFailure(callback: (name: string, error: unknown) => void): void {
    this.#onSurfaceFailure = callback;
  }

  /** A terrain failed to load; the previous one stays. */
  onTerrainFailure(callback: (name: string, error: unknown) => void): void {
    this.#onTerrainFailure = callback;
  }

  /**
   * The click being released keeps the selection if it hits nothing, and still selects what it hits. Cleared
   * once this event is over, because Cesium fires no click for a press that moved past its 5px tolerance.
   */
  keepSelectionOnEmptyClick(): void {
    this.#keepSelection = true;
    setTimeout(() => {
      this.#keepSelection = false;
    });
  }

  #pickGlobe(event: ScreenSpaceEventHandler.PositionedEvent): void {
    const at = this.#globeAt(event.position);
    if (at) {
      this.#onGlobePick(at.lat, at.lon);
    }
  }

  /** The ellipsoid under a canvas position, in degrees; undefined off the globe or the 2D map. */
  #globeAt(position: Cartesian2): { lat: number; lon: number } | undefined {
    const cartesian = this.viewer.camera.pickEllipsoid(position);
    if (!defined(cartesian)) {
      return undefined;
    }
    const cartographic = Cartographic.fromCartesian(cartesian);
    return { lat: CesiumMath.toDegrees(cartographic.latitude), lon: CesiumMath.toDegrees(cartographic.longitude) };
  }

  #openGlobeMenu(event: ScreenSpaceEventHandler.PositionedEvent): void {
    if (this.skyView.active) {
      return;
    }
    const { x, y } = event.position;
    const picked: unknown = this.viewer.scene.pick(event.position);
    const entity = defined(picked) ? (picked as { id?: unknown }).id : undefined;
    const station = this.sats.groundStations.find((candidate) => candidate.draws(entity));
    if (station) {
      this.#onGlobeMenu({ x, y, station: station.index });
      return;
    }
    const at = this.#globeAt(event.position);
    if (at) {
      this.#onGlobeMenu({ x, y, ...at });
    }
  }

  /** Cesium's own chrome is only the fullscreen button. */
  set showUI(enabled: boolean) {
    const fullscreen = this.viewer._fullscreenButton?._container;
    if (fullscreen) {
      fullscreen.style.visibility = enabled ? "" : "hidden";
    }
  }

  /**
   * Drawing-buffer pixels per CSS pixel: `native` or a number, as `pixelratio` holds it. With
   * `useBrowserRecommendedResolution` false, Cesium multiplies by the display's
   * ratio. No explicit render: `CesiumWidget.resize` requests one every frame.
   */
  set pixelRatio(ratio: string) {
    this.viewer.useBrowserRecommendedResolution = false;
    this.viewer.resolutionScale = resolutionScaleFor(ratio, window.devicePixelRatio);
  }

  /** One of `MSAA_RATES`. Changing the sample count requests no frame, hence the explicit render. */
  set msaa(rate: string) {
    this.viewer.scene.msaaSamples = msaaSamplesFor(rate);
    this.viewer.scene.requestRender();
  }

  /** Frames a second at most. */
  set frameRate(rate: FrameRate) {
    this.frameCap.intervalMs = frameIntervalFor(rate);
  }

  /**
   * Owned by the store: the Graphics panel and the benchmark panel both write it, and the
   * scene property is not reactive.
   */
  set requestRenderMode(value: boolean) {
    this.skyView.setRequestRenderMode(value);
    // Switching it on otherwise looks like a freeze.
    this.viewer.scene.requestRender();
  }

  /** False without float blending, where Cesium blends back to front regardless. */
  get orderIndependentTranslucencySupported(): boolean {
    return this.#oit?.isSupported() ?? false;
  }

  /**
   * Off by default. Its two float32 targets at full canvas size cost half of every frame
   * (25.1 → 13.3 ms at 6016×3160 on an M4 Pro), for differences only where translucent
   * geometry overlaps, and its blend is a depth-weighted average, not a correct layering.
   * Cesium offers only a constructor option, so this swaps the view's instance, which
   * `Scene` reads every frame; the targets are allocated on first use.
   */
  get orderIndependentTranslucency(): boolean {
    return this.orderIndependentTranslucencySupported && this.#view.oit !== undefined;
  }

  set orderIndependentTranslucency(enabled: boolean) {
    this.#view.oit = enabled ? this.#oit : undefined;
    // Cesium derives a command's OIT copy only while the command is dirty, then reads it
    // unchecked: a translucent command that stayed clean would throw in `Scene.render`.
    // A shadow change is the one signal that dirties every command.
    (this.viewer.scene as unknown as { _frameState: { shadowState: { lastDirtyTime: number } } })._frameState.shadowState.lastDirtyTime++;
    this.viewer.scene.requestRender();
  }

  /** Cesium's private `View`. */
  get #view(): { oit?: OrderIndependentTranslucency } {
    return (this.viewer.scene as unknown as { _view: { oit?: OrderIndependentTranslucency } })._view;
  }

  /**
   * Rejects if the faces fail to fetch. Fetched here, not by Cesium: Cesium fetches
   * inside `Scene.render`, where a 404 (`DeepStar2K` is absent until
   * `pnpm update-starmap` runs) takes the app down via `rethrowRenderErrors`.
   * The viewer starts with the built-in sky box, so sceneSync's watcher is not immediate.
   */
  async applyStarMap(name: string): Promise<void> {
    const generation = ++this.#starMapGeneration;
    const sources = starMapSources(name);
    const faces = sources === undefined ? undefined : await this.loadStarMapFaces(sources);
    if (generation !== this.#starMapGeneration) {
      return;
    }

    const previous = this.viewer.scene.skyBox;
    this.viewer.scene.skyBox = faces === undefined ? SkyBox.createEarthSkyBox() : new SkyBox({ sources: faces });
    // Scene destroys its sky box only with itself, so a swap leaks the old cube map
    // (100 MB for `DeepStar2K`, which Cesium keeps unmipmapped).
    previous?.destroy();
    // Nothing in Cesium requests a frame when a cube map lands.
    this.viewer.scene.requestRender();
  }

  /** Fetched as Cesium's `loadCubeMap` does; without `flipY` the sky is mirrored. */
  private async loadStarMapFaces(sources: StarMapSources): Promise<Record<keyof StarMapSources, ImageBitmap | HTMLImageElement>> {
    const entries = Object.entries(sources) as [keyof StarMapSources, string][];
    const images = await Promise.all(
      entries.map(async ([, url]) => {
        const image = await Resource.fetchImage({ url, flipY: true, preferImageBitmap: true });
        if (!image) {
          throw new Error(`Star map face ${url} did not load`);
        }
        return image;
      }),
    );
    return Object.fromEntries(entries.map(([face], index) => [face, images[index]])) as Record<keyof StarMapSources, ImageBitmap | HTMLImageElement>;
  }

  set background(active: boolean) {
    if (!active) {
      this.viewer.scene.backgroundColor = Color.TRANSPARENT;
      this.viewer.scene.moon = undefined;
      this.viewer.scene.skyAtmosphere = undefined;
      // Destroyed, not dropped: see `applyStarMap`.
      const skyBox = this.viewer.scene.skyBox;
      this.viewer.scene.skyBox = undefined;
      skyBox?.destroy();
      this.viewer.scene.sun = undefined;
      document.documentElement.style.background = "transparent";
      document.body.style.background = "transparent";
      const container = document.getElementById("cesiumContainer");
      if (container) container.style.background = "transparent";
    }
  }

  #addErrorHandler(): void {
    this.viewer.scene.rethrowRenderErrors = true;
    this.viewer.scene.renderError.addEventListener((scene: Scene, error: Error) => {
      console.error(scene, error);
      usePostHog().posthog.captureException(error);
    });

    // Cesium shows its panel for a render-loop error and goes no further, so wrap the panel.
    const widget = this.viewer.cesiumWidget;
    const proxied = widget.showErrorPanel;
    // eslint-disable-next-line @typescript-eslint/no-explicit-any
    widget.showErrorPanel = function widgetError(this: unknown, title: string, message: string, error: any) {
      proxied.apply(this, [title, message, error]);
      usePostHog().posthog.captureException(reportableError(error, title, message));
    };
  }
}
