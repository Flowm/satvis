// Where things are in the observer's sky, and where that lands on screen.
//
// The HUD tapes project through Cesium like the satellites do. A linear
// `(azimuth - heading) * pixelsPerDegree` breaks at the zenith, where the derived
// heading flips by 180°, and cannot express roll.

import { Cartesian2, Cartesian3, Math as CesiumMath, JulianDate, Matrix3, Ray } from "@cesium/core";
import { type Scene, SceneTransforms } from "@cesium/engine";

import { GridPositionProperty } from "@/modules/util/GridPositionProperty";
import { inEarthShadow, sunDirection, type Visibility, visibility } from "@/modules/util/visibility";

import type { SatelliteComponentCollection } from "./SatelliteComponentCollection";
import { enuDirection, normalizeAzimuth, type ObserverFrame } from "./skyGeometry";

export interface LookAngles {
  /** Degrees clockwise from north. */
  azimuth: number;
  /** Degrees above the horizon; negative is below it. */
  elevation: number;
  rangeKm: number;
}

export interface SkyTarget extends LookAngles {
  sat: SatelliteComponentCollection;
  name: string;
  /** Fixed frame. */
  position: Cartesian3;
  /** In CSS pixels; undefined below the horizon or behind the camera. */
  window: Cartesian2 | undefined;
  /** Whether it could be seen by eye, now, from the observer. */
  visibility: Visibility;
}

/** In metres. Any distance works if it dwarfs the eye height. */
const DIRECTION_DISTANCE = 1e7;

/** Reused: the sky view asks for every active satellite every frame. */
const deltaScratch = new Cartesian3();
const localScratch = new Cartesian3();

export function lookAngles(frame: ObserverFrame, target: Cartesian3): LookAngles {
  const delta = Cartesian3.subtract(target, frame.position, deltaScratch);
  const range = Cartesian3.magnitude(delta);
  if (range === 0) {
    return { azimuth: 0, elevation: 0, rangeKm: 0 };
  }
  const local = Matrix3.multiplyByVector(frame.fixedToEnu, delta, localScratch);
  const azimuth = normalizeAzimuth(CesiumMath.toDegrees(Math.atan2(local.x, local.y)));
  return { azimuth, elevation: elevationOf(local, range), rangeKm: range / 1000 };
}

export function directionToWorld(frame: ObserverFrame, azimuth: number, elevation: number, distance = DIRECTION_DISTANCE): Cartesian3 {
  const local = enuDirection(azimuth, elevation, distance);
  const enuToFixed = Matrix3.transpose(frame.fixedToEnu, new Matrix3());
  const offset = Matrix3.multiplyByVector(enuToFixed, local, new Cartesian3());
  return Cartesian3.add(frame.position, offset, offset);
}

/** Degrees above the observer's horizon; `sun` is a unit vector from `sunDirection`. */
export function sunElevation(frame: ObserverFrame, sun: Cartesian3): number {
  return elevationOf(Matrix3.multiplyByVector(frame.fixedToEnu, sun, new Cartesian3()), 1);
}

/** Degrees above the horizon of an east-north-up vector of length `length`. */
function elevationOf(local: Cartesian3, length: number): number {
  return CesiumMath.toDegrees(Math.asin(CesiumMath.clamp(local.z / length, -1, 1)));
}

/**
 * Degrees. A satellite further below the horizon is no target: the ground hides it, and
 * the horizon dips under 0° only by the eye's height, 3.2° from 10 km up.
 */
const MIN_TARGET_ELEVATION = -5;

/** The sine of MIN_TARGET_ELEVATION, against which `aboveTargetCutoff` compares. */
const SIN_MIN_TARGET_ELEVATION = Math.sin(CesiumMath.toRadians(MIN_TARGET_ELEVATION));

/**
 * Metres `target` stands above the cone at MIN_TARGET_ELEVATION, negative below it, without
 * the look angles' trigonometry. It changes no faster than the target's speed times
 * 1 - SIN_MIN_TARGET_ELEVATION.
 */
function heightOverTargetCutoff(frame: ObserverFrame, target: Cartesian3): number {
  const delta = Cartesian3.subtract(target, frame.position, deltaScratch);
  // The third row of the column-major fixedToEnu: up, in the fixed frame.
  const { fixedToEnu } = frame;
  const up = fixedToEnu[2]! * delta.x + fixedToEnu[5]! * delta.y + fixedToEnu[8]! * delta.z;
  return up - SIN_MIN_TARGET_ELEVATION * Cartesian3.magnitude(delta);
}

/**
 * For how long a sunk satellite cannot reach MIN_TARGET_ELEVATION: seconds either side of
 * `at`, while its samples stay at `revision`. A clock jump past the window is read from the
 * end sample held until the refill, so a refill must undo it.
 */
interface Sunk {
  at: JulianDate;
  seconds: number;
  samples: GridPositionProperty;
  revision: number;
}

/**
 * The satellites so far under MIN_TARGET_ELEVATION that they cannot reach it for a while,
 * which the sky view neither looks for nor moves: the ground hides them. Nine in ten of all
 * active are, and their positions alone took half of a frame's CPU.
 */
export class SunkSatellites {
  /** The observer the heights were measured from. */
  #frame: ObserverFrame | undefined;

  readonly #sunk = new Map<SatelliteComponentCollection, Sunk>();

  /** Forgets every satellite when the observer is no longer at `frame`. */
  observeFrom(frame: ObserverFrame): void {
    if (frame !== this.#frame) {
      this.#frame = frame;
      this.#sunk.clear();
    }
  }

  /** Whether `sat` was found too far under the cutoff to reach it by `time`, in either direction of time. */
  holds(sat: SatelliteComponentCollection, time: JulianDate): boolean {
    const sunk = this.#sunk.get(sat);
    return sunk !== undefined && sunk.samples.revision === sunk.revision && Math.abs(JulianDate.secondsDifference(time, sunk.at)) < sunk.seconds;
  }

  /**
   * Records `sat` `depth` metres under the cutoff at `time`; false if it was already. Only
   * a position from the grid is held: no other says when it changes.
   */
  sink(sat: SatelliteComponentCollection, depth: number, time: JulianDate): boolean {
    const samples = sat.props.trajectory.entityPosition;
    if (!(samples instanceof GridPositionProperty)) {
      return true;
    }
    const seconds = depth / (sat.props.orbit.maxFixedSpeedKmS * 1000 * (1 - SIN_MIN_TARGET_ELEVATION));
    const sunk = this.#sunk.get(sat);
    if (sunk) {
      JulianDate.clone(time, sunk.at);
      sunk.seconds = seconds;
      sunk.samples = samples;
      sunk.revision = samples.revision;
      return false;
    }
    this.#sunk.set(sat, { at: JulianDate.clone(time), seconds, samples, revision: samples.revision });
    return true;
  }

  /** Forgets `sat`, which may now be a target; true if it had sunk. */
  rise(sat: SatelliteComponentCollection): boolean {
    return this.#sunk.delete(sat);
  }

  clear(): void {
    this.#frame = undefined;
    this.#sunk.clear();
  }
}

/** Where a direction from the observer lands on screen, in CSS pixels. */
export function directionToWindow(scene: Scene, frame: ObserverFrame, azimuth: number, elevation: number): Cartesian2 | undefined {
  return SceneTransforms.worldToWindowCoordinates(scene, directionToWorld(frame, azimuth, elevation));
}

/**
 * Positions come from the entity's sampled property, so a target is where Cesium draws it.
 * Only a target above the horizon is projected: none below can be locked (`nearestTarget`).
 * A satellite under MIN_TARGET_ELEVATION is none: nine in ten of all active, whose look
 * angles and visibility took 8.7 ms of a 21 ms frame in Chromium. With `sunk`, one that
 * cannot have reached it since it was last found under it is not even positioned, and
 * `onSink` hears of each newly found under it.
 */
export function skyTargets(
  scene: Scene,
  frame: ObserverFrame,
  satellites: readonly SatelliteComponentCollection[],
  time: JulianDate,
  sunk?: SunkSatellites,
  onSink?: (sat: SatelliteComponentCollection) => void,
): SkyTarget[] {
  const sun = sunDirection(JulianDate.toDate(time).getTime(), new Cartesian3());
  const elevationOfSun = sunElevation(frame, sun);
  const targets: SkyTarget[] = [];
  sunk?.observeFrom(frame);
  for (const sat of satellites) {
    if (sunk?.holds(sat, time)) {
      continue;
    }
    const position = sat.props.trajectory.position(time);
    if (!position) {
      continue;
    }
    const height = heightOverTargetCutoff(frame, position);
    if (height < 0) {
      if (sunk?.sink(sat, -height, time)) {
        onSink?.(sat);
      }
      continue;
    }
    sunk?.rise(sat);
    const angles = lookAngles(frame, position);
    targets.push({
      ...angles,
      sat,
      name: sat.props.name,
      position,
      window: angles.elevation > 0 ? SceneTransforms.worldToWindowCoordinates(scene, position) : undefined,
      visibility: visibility(elevationOfSun, !inEarthShadow(position, sun), angles.rangeKm),
    });
  }
  return targets;
}

/** Reused: the ray is cast per candidate per frame. */
const occlusionRay = new Ray();
const occlusionHit = new Cartesian3();

/**
 * Keeps the crosshair consistent with the terrain depth test (`SkyView#enter`).
 * Picks against last frame's globe tiles, so it is false under a surface model.
 */
export function groundHides(scene: Scene, frame: ObserverFrame, position: Cartesian3): boolean {
  const direction = Cartesian3.subtract(position, frame.position, occlusionRay.direction);
  const range = Cartesian3.magnitude(direction);
  if (range === 0) {
    return false;
  }
  Cartesian3.divideByScalar(direction, range, direction);
  Cartesian3.clone(frame.position, occlusionRay.origin);
  const hit = scene.globe.pick(occlusionRay, scene, occlusionHit);
  return hit !== undefined && Cartesian3.distance(frame.position, hit) < range;
}

/**
 * Not `scene.pick`: its rectangle is in drawing-buffer pixels, so a CSS-pixel
 * radius would change with `?pixelratio`, and it searches in square rings rather
 * than by true distance. Targets below the horizon are dropped, not depth-tested.
 * `hidden` (a terrain ray) is asked nearest first, only until one passes.
 */
export function nearestTarget(targets: readonly SkyTarget[], center: Cartesian2, radiusPx: number, hidden: (target: SkyTarget) => boolean = () => false): SkyTarget | undefined {
  const inReach: { target: SkyTarget; distance: number }[] = [];
  for (const target of targets) {
    if (!target.window || target.elevation <= 0) {
      continue;
    }
    const distance = Cartesian2.distance(target.window, center);
    if (distance <= radiusPx) {
      inReach.push({ target, distance });
    }
  }
  return inReach.toSorted((a, b) => a.distance - b.distance).find(({ target }) => !hidden(target))?.target;
}
