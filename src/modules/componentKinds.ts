// What each component kind is: how it is created, follows the trajectory, is re-cut as
// time passes, and which representation fits the scene. The satellite's collection
// (SatelliteComponentCollection) holds them and asks.

import {
  BoundingSphere,
  Cartesian2,
  Cartesian3,
  Color,
  DistanceDisplayCondition,
  JulianDate,
  NearFarScalar,
  PerspectiveFrustum,
  type Quaternion,
  TimeInterval,
} from "@cesium/core";
import {
  CallbackProperty,
  ColorMaterialProperty,
  ConstantProperty,
  Entity,
  HorizontalOrigin,
  LabelGraphics,
  LabelStyle,
  ModelGraphics,
  PathGraphics,
  PointGraphics,
  PolylineGlowMaterialProperty,
  PolylineGraphics,
  type SampledPositionProperty,
  SceneMode,
  VelocityOrientationProperty,
} from "@cesium/engine";
import type { Viewer } from "@cesium/widgets";
import CesiumSensorVolumes from "cesium-sensor-volumes";

import type { SATELLITE_COMPONENTS } from "@/config/components";
import { defaultViewDistance } from "@/config/defaultView";
import { modelLevel } from "@/config/modelLevels";
import { ORBIT_CLASS_COLOR, type OrbitClass } from "@/config/orbitClass";
import type { ModelLod } from "@/config/satelliteMetadata";
import { MIN_DRAWABLE_POSITIONS } from "@/modules/util/drawablePositions";
import { GroundTrack, type GroundTrackBatch, RIBBON_COLOR } from "@/modules/util/GroundTrackBatch";
import { satellitePath } from "@/modules/util/MapPathVisualizer";
import { OrbitRotations } from "@/modules/util/OrbitRotations";
import { BatchedLine, MAX_LINE_FLOATS, type PolylineBatch } from "@/modules/util/PolylineBatch";

import {
  coneDescription,
  coneOrientation,
  FAN_ALONG_HALF_ANGLE,
  fanOrientation,
  fanShape,
  groundTrackSwath,
  modelUrl,
  orbitPathTimes,
  orbitTrackTimes,
  orbitUsesPathGraphic,
} from "./satelliteGraphics";
import type { SatelliteProperties } from "./SatelliteProperties";

/** A BatchedLine when merged into a shared orbit batch, a GroundTrack in the ground-track batch. */
export type Component = Entity | BatchedLine | GroundTrack;

export type ComponentName = (typeof SATELLITE_COMPONENTS)[number];

/** The shared batches a satellite draws its orbit lines and its ground track into. */
export interface SatelliteBatches {
  /** Inertial: the Orbit component's closed ellipse. */
  orbits: PolylineBatch;
  /** Fixed: the Orbit track component's Earth-relative path. */
  tracks: PolylineBatch;
  /** Fixed: the Ground track component's ribbons, clipped to the clock in the shader. */
  groundTracks: GroundTrackBatch;
}

/** A shared batch, which draws the components it holds. */
export interface ComponentBatch {
  /** Drawn from the batch's next build. */
  add(component: Component): void;
  /** Gone with the batch's next build. */
  remove(component: Component): void;
}

/** How the sky view draws a satellite by its visibility (CONTEXT.md); "normal" outside it. */
export type SkyAppearance = "normal" | "dimmedDaylight" | "dimmedDark" | "hidden";

/** What a kind may ask of the satellite it draws. */
export interface ComponentHost {
  readonly viewer: Viewer;
  readonly props: SatelliteProperties;
  readonly batches: SatelliteBatches;
  readonly isTracked: boolean;
  readonly model: ModelSize;
  /** What a click selects: the first Entity created. */
  readonly defaultEntity: Entity | undefined;
  /** Set by the sky view each frame. */
  readonly skyAppearance: SkyAppearance;
  /** An entity named after the satellite, framed for tracking. */
  entity(key: string, graphics: unknown, position: unknown): Entity;
  /** The station of the pass containing `time`, else the first station. */
  groundStationAt(time: JulianDate): Cartesian3 | undefined;
}

/** A kind of component. Only `create` and `bind` are required. */
export interface ComponentKind {
  /** Undefined when the satellite cannot draw it: no model file, not LEO, too few positions. */
  create(host: ComponentHost): Component | undefined;
  /** The batch a component of this kind that is no Entity is drawn into. */
  batch?(host: ComponentHost): ComponentBatch;
  /**
   * Binds the component to the trajectory's current properties, once on creation and
   * after every top-up (`refilled`). "recreate" when it cannot follow in place, "recut"
   * when it follows by `recut`.
   */
  bind(component: Component, host: ComponentHost, refilled: boolean): "recreate" | "recut" | void;
  /** Cut anew as simulation time passes. Returns what is drawn now. */
  recut?(component: Component, host: ComponentHost, time: JulianDate): Component;
  /** Whether the component still suits the scene mode and the tracking, else it is recreated. */
  fits?(component: Component, host: ComponentHost): boolean;
  /** Applies `host.skyAppearance`: on creation unless it is "normal", and on every change. */
  appear?(component: Component, host: ComponentHost): void;
}

/** Converted once and shared by every point, like Cesium's own Color constants. */
const POINT_COLOR = Object.fromEntries(Object.entries(ORBIT_CLASS_COLOR).map(([orbitClass, hex]) => [orbitClass, Color.fromCssColorString(hex)])) as Record<OrbitClass, Color>;

/** The point's and the label's; a model is never dimmed, only hidden. */
interface Palette {
  point: Record<OrbitClass, Color>;
  outline: Color;
}

/** The normal colours, or all of them at `alpha`. */
function palette(alpha?: number): Palette {
  if (alpha === undefined) {
    return { point: POINT_COLOR, outline: Color.DIMGREY };
  }
  return {
    point: Object.fromEntries(Object.entries(POINT_COLOR).map(([orbitClass, color]) => [orbitClass, color.withAlpha(alpha)])) as Record<OrbitClass, Color>,
    outline: Color.DIMGREY.withAlpha(alpha),
  };
}

/**
 * An unseen satellite stays visible enough to lock onto, not to look for. On a dark sky
 * it must stand apart from the visible ones: at 0.5 a dimmed orange GEO point was as
 * bright as a visible grey one. Daylight dims every satellite alike, so it needs no
 * contrast, and 0.22 vanished against the blue.
 */
const PALETTES: Record<Exclude<SkyAppearance, "hidden">, Palette> = { normal: palette(), dimmedDaylight: palette(0.6), dimmedDark: palette(0.3) };

/**
 * CSS pixels, the tracked satellite's orbit and orbit track paths. At 2 px the orbits
 * bunched around a zoomed-out globe read as bold; 1 px draws two thirds of their light.
 */
const ORBIT_WIDTH = 1;

/**
 * The batched lines' colours. A path is 1.5 CSS px wide at alpha 0.15 (Cesium adds half a
 * pixel), a batched line 1 CSS px, so it carries the same light at half again the alpha.
 */
export const ORBIT_LINE_COLOR = Color.WHITE.withAlpha(0.225);
export const ORBIT_TRACK_LINE_COLOR = Color.GOLD.withAlpha(0.225);

/**
 * The ground track fan's line on the ground, the ribbon's red brightened: it stands out on cloud
 * and on the basemap's yellow-green land, where the granule outlines' yellow did not.
 */
const FAN_LINE_COLOR = Color.fromCssColorString("#ff4433").withAlpha(0.9);

/**
 * When each batched orbit was cut, in simulation time. Past half a period it is recut
 * on the next refill, so the satellite never reaches the drift ramp's quarter.
 */
const orbitCutAt = new WeakMap<BatchedLine, JulianDate>();

// CSS pixels.
const LABEL_OFFSET = 10;
const LABEL_MODEL_GAP = 4;
/** Below this across, a model is too small to stand in for its point. */
const MODEL_MARKER_PIXELS = 10;

/** For a model not loaded yet: a small satellite's. */
const FALLBACK_MODEL_RADIUS = 2.5;

/** `BoundingSphereState.PENDING`, which the engine's type declarations do not export. */
const BOUNDING_SPHERE_PENDING = 1;
const BOUNDING_SPHERE_DONE = 0;

/**
 * The smallest a model is drawn, in css pixels, by its bounding-sphere diameter in
 * metres: a cubesat at 20, Landsat at 55, the ISS at 72. A cube root, not a log: a
 * log drew a compact cubesat as large as Landsat.
 */
export function modelMinimumPixelSize(diameter: number): number {
  return Math.min(72, Math.max(20, 23 * Math.cbrt(diameter)));
}

/** `DataSourceDisplay.getBoundingSphere`, which Cesium marks private. */
type BoundingSphereLookup = (entity: Entity, allowPartial: boolean, result: BoundingSphere) => number;

function boundingSphereLookup(viewer: Viewer): BoundingSphereLookup | undefined {
  // eslint-disable-next-line @typescript-eslint/no-explicit-any
  const display = viewer.dataSourceDisplay as any;
  return typeof display?.getBoundingSphere === "function" ? (display.getBoundingSphere.bind(display) as BoundingSphereLookup) : undefined;
}

/**
 * How large a satellite's 3D model is drawn, which its point, label and tracking defer
 * to, and which of its files draws it (ADR 0007): a lower-detail copy while it is small,
 * its file once it is not or while it is tracked. It measures the level drawn, so the
 * file is not loaded while the model stays small.
 */
export class ModelSize {
  static readonly #sphereScratch = new BoundingSphere();
  static readonly #pixelScratch = new Cartesian2();

  readonly #viewer: Viewer;

  /** The model's entity, then one per copy, most detailed first; empty without a model. */
  readonly #levels: () => readonly Entity[];

  readonly #lods: () => readonly ModelLod[];

  readonly #tracked: () => boolean;

  /** The level measured and drawn; the coarsest until the model has been measured. */
  #drawn: number | undefined;

  /** The level the size asks for, shown so it loads; `#drawn` stays shown until it has. */
  #wanted: number | undefined;

  /**
   * The levels whose own entities were shown. Cesium answers FAILED for a model entity it
   * has not created, as it creates none while hidden, and evaluates the entities' show
   * callbacks in no fixed order: only a level its own callback showed can have failed.
   */
  #tried = new Set<number>();

  constructor(viewer: Viewer, levels: () => readonly Entity[], lods: () => readonly ModelLod[], tracked: () => boolean) {
    this.#viewer = viewer;
    this.#levels = levels;
    this.#lods = lods;
    this.#tracked = tracked;
  }

  /** "ready" leaves the drawn level's bounding sphere in #sphereScratch. */
  state(): "none" | "loading" | "ready" | "failed" {
    const levels = this.#levels();
    return this.#stateOf(levels[Math.min(this.#drawn ?? levels.length - 1, levels.length - 1)]);
  }

  #stateOf(model: Entity | undefined): "none" | "loading" | "ready" | "failed" {
    const lookup = boundingSphereLookup(this.#viewer);
    if (!model || !lookup) {
      return "none";
    }
    try {
      const state = lookup(model, false, ModelSize.#sphereScratch);
      return state === BOUNDING_SPHERE_DONE ? "ready" : state === BOUNDING_SPHERE_PENDING ? "loading" : "failed";
    } catch {
      // Cesium throws, rather than answering PENDING, for an entity added since its last update.
      return "loading";
    }
  }

  /**
   * Whether `level`, 0 for the file and `i + 1` for copy `i`, is shown now: the level
   * the size asks for, and the one drawn until that has loaded. A hidden model is never
   * loaded, so the one asked for is shown while it loads.
   */
  shows(level: number): boolean {
    const levels = this.#levels();
    if (levels.length <= 1) {
      return true;
    }
    this.#drawn ??= levels.length - 1;
    // A copy that cannot load gives way to the next finer level, at worst the file.
    while (this.#drawn > 0 && this.#failed(levels, this.#drawn)) {
      this.#drawn -= 1;
      this.#wanted = this.#drawn;
    }
    const diameter = this.pixelDiameter();
    const asked = this.#tracked() ? 0 : diameter === undefined ? (this.#wanted ?? this.#drawn) : modelLevel(diameter, this.#drawn, this.#lods());
    const capped = Math.min(asked, levels.length - 1);
    this.#wanted = this.#failed(levels, capped) ? this.#drawn : capped;
    if (this.#wanted !== this.#drawn && this.#stateOf(levels[this.#wanted]) === "ready") {
      this.#drawn = this.#wanted;
    }
    const shown = level === this.#wanted || level === this.#drawn;
    if (shown) {
      this.#tried.add(level);
    }
    return shown;
  }

  /** The level measured and drawn now; undefined until the model is first shown. */
  get drawnLevel(): number | undefined {
    return this.#drawn;
  }

  /** Whether `level` was shown and its model failed to load. */
  #failed(levels: readonly Entity[], level: number): boolean {
    return this.#tried.has(level) && this.#stateOf(levels[level]) === "failed";
  }

  /** Forgets the levels of a model removed, so it comes back from the coarsest. */
  reset(): void {
    this.#drawn = undefined;
    this.#wanted = undefined;
    this.#tried.clear();
  }

  /** Whether the level drawn or the one asked for is still loading, which Cesium does only on rendered frames. */
  get pending(): boolean {
    if (this.state() === "loading") {
      return true;
    }
    const wanted = this.#wanted === undefined || this.#wanted === this.#drawn ? undefined : this.#levels()[this.#wanted];
    return wanted !== undefined && this.#stateOf(wanted) === "loading";
  }

  radius(): number {
    return this.state() === "ready" ? ModelSize.#sphereScratch.radius : FALLBACK_MODEL_RADIUS;
  }

  /**
   * The scale at which the model is its minimum size from the default view's distance,
   * so further out it shrinks with the globe. A fixed 10,000x held a cubesat under a
   * pixel at the default view.
   */
  maximumScale(): number | undefined {
    const { camera, canvas, globe } = this.#viewer.scene;
    if (!(camera.frustum instanceof PerspectiveFrustum) || camera.frustum.fov === undefined || canvas.clientHeight === 0) {
      return undefined;
    }
    const distance = defaultViewDistance(camera.frustum.fov, canvas.clientWidth / canvas.clientHeight, globe.ellipsoid.maximumRadius);
    const pixel = camera.frustum.getPixelDimensions(canvas.clientWidth, canvas.clientHeight, distance, 1, ModelSize.#pixelScratch);
    const diameter = 2 * this.radius();
    return (modelMinimumPixelSize(diameter) * Math.max(pixel.x, pixel.y)) / diameter;
  }

  /**
   * How wide Cesium draws the model's bounding sphere, in CSS pixels, at most the canvas
   * diagonal; undefined while it is not drawn. Never infinite: the label's pixel offset
   * reads it, and an infinite offset turns its billboard collection's bounding radius into
   * NaN (0 × Infinity), which stops rendering in Cesium's frustum split.
   */
  pixelDiameter(): number | undefined {
    if (this.state() !== "ready") {
      return undefined;
    }
    const sphere = ModelSize.#sphereScratch;
    const diameter = 2 * sphere.radius;
    if (!(diameter > 0)) {
      return undefined;
    }
    const { scene } = this.#viewer;
    // A frame skipped for a lost drawing buffer still ticks the clock, which asks this; Cesium throws on it.
    if (scene.drawingBufferWidth === 0 || scene.drawingBufferHeight === 0) {
      return undefined;
    }
    const fillsView = Math.hypot(scene.canvas.clientWidth, scene.canvas.clientHeight);
    const metresPerPixel = scene.camera.getPixelSize(sphere, scene.drawingBufferWidth, scene.drawingBufferHeight);
    // Zero with the camera inside the sphere, where Cesium measures no distance to it.
    if (!(metresPerPixel > 0)) {
      return fillsView;
    }
    const scale = Math.min(Math.max(1, (modelMinimumPixelSize(diameter) * metresPerPixel) / diameter), this.maximumScale() ?? Infinity);
    return Math.min((scale * diameter) / metresPerPixel, fillsView);
  }
}

/** One level of a satellite's model: 0 its file, `i + 1` its copy `i`. */
function modelGraphics(host: ComponentHost, file: string, level: number): ModelGraphics {
  return new ModelGraphics({
    uri: modelUrl(file),
    minimumPixelSize: new CallbackProperty(() => modelMinimumPixelSize(2 * host.model.radius()), false),
    maximumScale: new CallbackProperty(() => host.model.maximumScale(), false),
    ...(host.props.model?.lods?.length && { show: new CallbackProperty(() => host.model.shows(level), false) }),
  });
}

/**
 * The entities of the model's lower-detail copies (ADR 0007), most detailed first, which
 * the satellite adds, binds and styles with its "3D model". A pick on one stands for it.
 */
export function modelCopies(host: ComponentHost): Entity[] {
  return (host.props.model?.lods ?? []).map((lod, i) => atSatellite(host, "model", modelGraphics(host, lod.file, i + 1)));
}

/**
 * Has the point give way to the model once that is drawn large enough, only while the
 * model is shown: Cesium evaluates a point's show callback every tick, and at 11,140
 * Starlink points it was most of the tick, where a large group draws no model.
 */
export function deferPointToModel(point: Component | undefined, host: ComponentHost, modelShown: boolean): void {
  if (point instanceof Entity && point.point) {
    point.point.show = modelShown ? new CallbackProperty(() => (host.model.pixelDiameter() ?? 0) < MODEL_MARKER_PIXELS, false) : undefined;
  }
}

/** Follows the satellite, facing along its velocity. */
function bindAtSatellite(component: Component, host: ComponentHost): void {
  const position = host.props.trajectory.entityPosition;
  if (component instanceof Entity && position) {
    if (component.position !== position) component.position = position as typeof component.position;
    // Replacing the orientation leaves its velocity subscribed to every future refill.
    if (component.orientation instanceof VelocityOrientationProperty) {
      component.orientation.position = position;
    } else {
      component.orientation = new VelocityOrientationProperty(position) as unknown as typeof component.orientation;
    }
  }
}

/** An entity at the satellite, positioned by the grid property. Not for path graphics: Cesium sub-samples densely only a `SampledPositionProperty`. */
function atSatellite(host: ComponentHost, key: string, graphics: unknown): Entity {
  return host.entity(key, graphics, host.props.trajectory.entityPosition);
}

/** Shows or hides the entity, and has `restyle` colour its graphics. */
function appearAtSatellite(component: Component, host: ComponentHost, restyle: (entity: Entity, colors: Palette) => void): void {
  if (component instanceof Entity) {
    const appearance = host.skyAppearance;
    component.show = appearance !== "hidden";
    restyle(component, PALETTES[appearance === "hidden" ? "normal" : appearance]);
  }
}

/** The tracked satellite's lines are paths, which follow it; outside 3D every one is, as a batch draws only there. */
function drawnAsPath(host: ComponentHost): boolean {
  return orbitUsesPathGraphic(host.isTracked, host.viewer.scene.mode === SceneMode.SCENE3D);
}

/** PathVisualizer samples at the stored times only for a SampledPositionProperty. */
function orbitPath(host: ComponentHost, path: PathGraphics, position: SampledPositionProperty | undefined): Entity {
  const entity = host.entity("path", path, position);
  return satellitePath(entity, host.props.orbit.maxFixedSpeedKmS, () => !!host.viewer.trackedEntity && host.isTracked);
}

function fitsDrawing(component: Component, host: ComponentHost): boolean {
  return drawnAsPath(host) ? component instanceof Entity : component instanceof BatchedLine;
}

/** BatchedLine copies its points before the next satellite reuses them. */
const orbitSamples = { loop: [] as Cartesian3[], positions: [] as Cartesian3[], rotations: new OrbitRotations() };

function orbitTrackLine(host: ComponentHost, time: JulianDate): BatchedLine | undefined {
  const packed = host.props.trajectory.packedTrack(time, MAX_LINE_FLOATS / 3);
  return packed && packed.points.length >= MIN_DRAWABLE_POSITIONS * 3 ? new BatchedLine(packed) : undefined;
}

/** Keyed by the config list, so a component without a kind is a compile error. */
export const COMPONENT_KINDS: Record<ComponentName, ComponentKind> = {
  /**
   * Coloured like the satellite browser's orbit badge. At 6 px a full Starlink
   * activation hides the globe; the outline keeps points visible on bright imagery.
   */
  Point: {
    create: (host) =>
      atSatellite(
        host,
        "point",
        new PointGraphics({
          pixelSize: 4,
          color: POINT_COLOR[host.props.orbitClass],
          outlineColor: Color.DIMGREY,
          outlineWidth: 1,
        }),
      ),
    bind: bindAtSatellite,
    appear: (component, host) =>
      appearAtSatellite(component, host, ({ point }, colors) => {
        if (point) {
          point.color = new ConstantProperty(colors.point[host.props.orbitClass]);
          point.outlineColor = new ConstantProperty(colors.outline);
        }
      }),
  },

  /** The LEO point's grey, not white: white labels outshouted the points they named. */
  Label: {
    create: (host) =>
      atSatellite(
        host,
        "label",
        new LabelGraphics({
          text: host.props.name,
          font: "13px Arial",
          fillColor: POINT_COLOR.LEO,
          style: LabelStyle.FILL_AND_OUTLINE,
          outlineColor: Color.DIMGREY,
          outlineWidth: 2,
          horizontalOrigin: HorizontalOrigin.LEFT,
          pixelOffset: host.props.model
            ? new CallbackProperty(
                (_time, result?: Cartesian2) => Cartesian2.fromElements(Math.max(LABEL_OFFSET, (host.model.pixelDiameter() ?? 0) / 2 + LABEL_MODEL_GAP), 0, result),
                false,
              )
            : new Cartesian2(LABEL_OFFSET, 0),
          distanceDisplayCondition: new DistanceDisplayCondition(2000, 8e7),
          translucencyByDistance: new NearFarScalar(6e7, 1.0, 8e7, 0.0),
        }),
      ),
    bind: bindAtSatellite,
    appear: (component, host) =>
      appearAtSatellite(component, host, ({ label }, colors) => {
        if (label) {
          label.fillColor = new ConstantProperty(colors.point.LEO);
          label.outlineColor = new ConstantProperty(colors.outline);
        }
      }),
  },

  /** The only component drawn in the inertial frame. Batched in 3D, a path otherwise and for the tracked satellite. */
  Orbit: {
    create: (host) => {
      const { trajectory } = host.props;
      if (drawnAsPath(host)) {
        trajectory.requireInertial();
        const path = new PathGraphics({
          ...orbitPathTimes(host.props.orbit.orbitalPeriod),
          material: Color.WHITE.withAlpha(0.15),
          resolution: 600,
          width: ORBIT_WIDTH,
        });
        return orbitPath(host, path, trajectory.inertial);
      }
      const now = host.viewer.clock.currentTime;
      const positions = trajectory.positionsForNextOrbit(now, orbitSamples);
      const line = positions.length >= MIN_DRAWABLE_POSITIONS ? new BatchedLine(positions) : undefined;
      if (line) {
        orbitCutAt.set(line, JulianDate.clone(now));
      }
      return line;
    },
    batch: (host) => host.batches.orbits,
    bind: (component, host, refilled) => {
      if (component instanceof Entity) {
        host.props.trajectory.requireInertial();
        component.position = host.props.trajectory.inertial;
        return undefined;
      }
      // Every refill recreating it rebuilt a batch chunk ten times a second at x1 with all active.
      const cutAt = component instanceof BatchedLine ? orbitCutAt.get(component) : undefined;
      const age = cutAt && Math.abs(JulianDate.secondsDifference(host.viewer.clock.currentTime, cutAt));
      return refilled && (age === undefined || age >= (host.props.orbit.orbitalPeriod * 60) / 2) ? "recreate" : undefined;
    },
    fits: fitsDrawing,
  },

  /** Earth-fixed, one period ahead. Batched like the Orbit. */
  "Orbit track": {
    create: (host) => {
      if (drawnAsPath(host)) {
        const path = new PathGraphics({
          ...orbitTrackTimes(host.props.orbit.orbitalPeriod),
          material: Color.GOLD.withAlpha(0.15),
          resolution: 600,
          width: ORBIT_WIDTH,
        });
        host.props.trajectory.requireSampled();
        return orbitPath(host, path, host.props.trajectory.fixed);
      }
      return orbitTrackLine(host, host.viewer.clock.currentTime);
    },
    batch: (host) => host.batches.tracks,
    bind: (component, host, refilled) => {
      if (component instanceof Entity) {
        // A path needs the sampled property, not the grid.
        host.props.trajectory.requireSampled();
        component.position = host.props.trajectory.fixed;
        return undefined;
      }
      // The sample window moved: re-cut with replace() rather than rebuild the membership.
      return refilled ? "recut" : undefined;
    },
    /**
     * Puts the batched track's head back on the satellite. No model matrix keeps a
     * fixed-frame track current. The batch coalesces every `replace` into one
     * primitive rebuild.
     */
    recut: (component, host, time) => {
      if (!(component instanceof BatchedLine)) {
        return component;
      }
      const next = orbitTrackLine(host, time);
      return next && host.batches.tracks.replace(component, next) ? next : component;
    },
    fits: fitsDrawing,
  },

  /** A ribbon in the shared GroundTrackBatch, whose shader clips it to the clock every frame. */
  "Ground track": {
    create: (host) => {
      const swath = groundTrackSwath(host.props.orbitClass, host.props.swathExtents);
      const interval = host.props.trajectory.interval;
      if (!swath || !interval || !TimeInterval.contains(interval, host.viewer.clock.currentTime)) {
        return undefined;
      }
      return new GroundTrack(host.props.trajectory, swath, () => host.defaultEntity ?? host.props.name);
    },
    batch: (host) => host.batches.groundTracks,
    bind: (component, host, refilled) => {
      if (refilled && component instanceof GroundTrack) {
        host.batches.groundTracks.refilled(component);
      }
    },
  },

  "Sensor cone": {
    create: (host) => {
      const description = coneDescription(host.props.orbitClass, host.props.coneFovDeg);
      if (!description) {
        return undefined;
      }
      const entity = new Entity();
      entity.addProperty("conicSensor");
      // eslint-disable-next-line @typescript-eslint/no-explicit-any
      (entity as any).conicSensor = new CesiumSensorVolumes.ConicSensorGraphics({
        radius: description.radiusMeters,
        innerHalfAngle: description.innerHalfAngleRad,
        outerHalfAngle: description.outerHalfAngleRad,
        lateralSurfaceMaterial: Color.GOLD.withAlpha(0.15),
        intersectionColor: Color.GOLD.withAlpha(0.3),
        intersectionWidth: 1,
      });
      return entity;
    },
    bind: (component, host) => {
      const { trajectory } = host.props;
      if (component instanceof Entity && trajectory.entityPosition) {
        component.position = trajectory.entityPosition as typeof component.position;
        component.orientation = new CallbackProperty(
          (time?: JulianDate) => coneOrientation(trajectory.position(time as JulianDate)),
          false,
        ) as unknown as typeof component.orientation;
      }
    },
  },

  /**
   * The instrument's scan line: a thin fan from the satellite across the track to its swath
   * extents, the ground track's ribbon's at the satellite, whose line on the ground is the
   * edge a granule is sensed behind (ADR 0023).
   */
  "Ground track fan": {
    create: (host) => {
      if (!groundTrackSwath(host.props.orbitClass, host.props.swathExtents)) {
        return undefined;
      }
      const entity = new Entity();
      entity.addProperty("rectangularSensor");
      const sensor = new CesiumSensorVolumes.RectangularSensorGraphics();
      sensor.yHalfAngle = new ConstantProperty(FAN_ALONG_HALF_ANGLE);
      // The ribbon's colour, as the fan is its edge at the satellite.
      sensor.lateralSurfaceMaterial = new ColorMaterialProperty(RIBBON_COLOR);
      sensor.intersectionColor = new ConstantProperty(FAN_LINE_COLOR);
      sensor.intersectionWidth = new ConstantProperty(2);
      // eslint-disable-next-line @typescript-eslint/no-explicit-any
      (entity as any).rectangularSensor = sensor;
      return entity;
    },
    bind: (component, host) => {
      const { trajectory, swathExtents } = host.props;
      if (!(component instanceof Entity) || !trajectory.entityPosition) {
        return;
      }
      // The callbacks run per frame, each for the same time: the shape is found once for it.
      let shapeAt: JulianDate | undefined;
      let shape: ReturnType<typeof fanShape>;
      const shapeFor = (time: JulianDate) => {
        if (shapeAt === undefined || !JulianDate.equals(shapeAt, time)) {
          shapeAt = JulianDate.clone(time, shapeAt);
          shape = fanShape(swathExtents, trajectory.position(time));
        }
        return shape;
      };
      const next = new JulianDate();
      component.position = trajectory.entityPosition as typeof component.position;
      component.orientation = new CallbackProperty((time?: JulianDate, result?: Quaternion) => {
        const at = time as JulianDate;
        const roll = shapeFor(at)?.rollRad;
        return roll === undefined ? undefined : fanOrientation(trajectory.position(at), trajectory.position(JulianDate.addSeconds(at, 1, next)), roll, result);
      }, false) as unknown as typeof component.orientation;
      // eslint-disable-next-line @typescript-eslint/no-explicit-any
      const sensor = (component as any).rectangularSensor as InstanceType<typeof CesiumSensorVolumes.RectangularSensorGraphics>;
      sensor.xHalfAngle = new CallbackProperty((time?: JulianDate) => shapeFor(time as JulianDate)?.xHalfAngleRad ?? 0, false);
      sensor.radius = new CallbackProperty((time?: JulianDate) => shapeFor(time as JulianDate)?.radiusMeters ?? 0, false);
    },
  },

  /** Only satellites a model manifest lists have one (ADR 0007). */
  "3D model": {
    create: (host) => {
      const model = host.props.model;
      if (!model) {
        return undefined;
      }
      return atSatellite(host, "model", modelGraphics(host, model.file, 0));
    },
    bind: bindAtSatellite,
    /** Shown or hidden, never dimmed: docs/adr/0010-sky-visibility.md. */
    appear: (component, host) => appearAtSatellite(component, host, () => {}),
  },

  "Ground station link": {
    create: (host) => {
      const { trajectory, passPredictor } = host.props;
      const polyline = new PolylineGraphics({
        material: new PolylineGlowMaterialProperty({
          glowPower: 0.5,
          color: Color.FORESTGREEN,
        }),
        // Cesium reads the positions before `show`, every frame: outside a pass, none.
        positions: new CallbackProperty(
          (time?: JulianDate) => (passPredictor.inPass(time as JulianDate) ? [trajectory.position(time as JulianDate), host.groundStationAt(time as JulianDate)] : undefined),
          false,
        ),
        // Reading the passes keeps their window around the clock for an unselected satellite.
        show: new CallbackProperty((time?: JulianDate) => {
          passPredictor.passes(time as JulianDate);
          return passPredictor.inPass(time as JulianDate);
        }, false),
        width: 5,
      });
      return atSatellite(host, "polyline", polyline);
    },
    bind: bindAtSatellite,
  },
};

/**
 * Drawn into a shared batch in 3D and as entities elsewhere, so a scene morph has to
 * recreate them. The ground track's batch draws in every scene mode.
 */
export const BATCHED_COMPONENTS = (Object.keys(COMPONENT_KINDS) as ComponentName[]).filter(
  (name) => COMPONENT_KINDS[name].batch !== undefined && COMPONENT_KINDS[name].fits !== undefined,
);

export function componentKind(name: string): ComponentKind | undefined {
  return (COMPONENT_KINDS as Record<string, ComponentKind | undefined>)[name];
}
