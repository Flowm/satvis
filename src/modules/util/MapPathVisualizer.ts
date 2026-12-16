import { Cartesian3, Ellipsoid, GeographicProjection, JulianDate, OrthographicOffCenterFrustum } from "@cesium/core";
import { type Entity, type EntityCollection, PathVisualizer, type Scene, SceneMode } from "@cesium/engine";

import { indexVisualizerItems } from "./visualizerItems";

interface SatellitePath {
  /** Upper bound in the fixed frame, metres per second. */
  speed: number;
  tracked: () => boolean;
}

const paths = new WeakMap<Entity, SatellitePath>();

/** Only these paths have constant style, fixed lead and trail times, and a known speed bound. */
export function satellitePath(entity: Entity, speedKmS: number, tracked: () => boolean): Entity {
  paths.set(entity, { speed: speedKmS * 1000, tracked });
  return entity;
}

const scratch = new Cartesian3();
const instant = new JulianDate();

/** Simulation seconds. A change in one path's vertex count rebuilds Cesium's buffers for all of them. */
const GROUP_SECONDS = 0.25;

/** In 2D Cesium draws the samples in the fixed frame. Only the ends and the vertex at the clock move. */
function nearestAxis(entity: Entity, time: JulianDate): number {
  const path = entity.path!;
  const distance = (offset: number) => {
    const position = entity.position?.getValue(JulianDate.addSeconds(time, offset, instant), scratch);
    return position ? Math.hypot(position.x, position.y) : 0;
  };
  const trail = path.trailTime!.getValue(time);
  return Math.min(trail ? distance(-trail) : Infinity, distance(0), distance(path.leadTime!.getValue(time)));
}

/** PathVisualizer reads only _items.values in update, like PointVisualizer. */
interface Item {
  entity: Entity;
}

interface DrawnPath {
  time: JulianDate;
  axisDistance: number;
}

/** Keep Cesium's projected polyline until any moving vertex could be half a device pixel away. */
export class MapPathVisualizer extends PathVisualizer {
  readonly #scene: Scene;
  readonly #remove: () => void;
  readonly #due: Item[] = [];
  readonly #drawn = new Map<Entity, DrawnPath>();
  #groupTime: JulianDate | undefined;

  constructor(scene: Scene, collection: EntityCollection) {
    super(scene, collection);
    indexVisualizerItems(this);
    this.#scene = scene;
    this.#remove = collection.collectionChanged.addEventListener((_collection, _added, removed, changed) => {
      // A trajectory can refill even with the clock paused.
      for (const entity of removed) this.#drawn.delete(entity);
      for (const entity of changed) this.#drawn.delete(entity);
    });
  }

  override update(time: JulianDate): boolean {
    const scene = this.#scene;
    const frustum = scene.camera.frustum;
    if (
      scene.mode !== SceneMode.SCENE2D ||
      !(scene.mapProjection instanceof GeographicProjection) ||
      !(frustum instanceof OrthographicOffCenterFrustum) ||
      frustum.left === undefined ||
      frustum.right === undefined ||
      scene.drawingBufferWidth <= 0
    ) {
      this.#drawn.clear();
      return super.update(time);
    }

    const internals = this as unknown as { _items: { values: Item[] } };
    const all = internals._items;
    // With no paths left Cesium frees its polyline collection.
    if (all.values.length === 0) return super.update(time);
    const halfPixel = (frustum.right - frustum.left) / (2 * scene.drawingBufferWidth);
    // Bring nearby updates forward together. A zoom or a clock jump can still force an update on any frame.
    const group = !this.#groupTime || Math.abs(JulianDate.secondsDifference(time, this.#groupTime)) >= GROUP_SECONDS;
    const now = JulianDate.clone(time);
    if (group) this.#groupTime = now;
    const due = this.#due;
    due.length = 0;
    for (const item of all.values) {
      const entity = item.entity;
      const path = paths.get(entity);
      if (path && !path.tracked()) {
        const last = this.#drawn.get(entity);
        if (last) {
          const elapsed = Math.abs(JulianDate.secondsDifference(time, last.time));
          const travel = (elapsed + (group ? GROUP_SECONDS : 0)) * path.speed;
          // Longitude stretches by R / distance to the polar axis. Allow the full travel toward
          // it and 1% for the ellipsoid's tighter meridional curvature near the equator.
          if (travel * Ellipsoid.WGS84.maximumRadius * 1.01 < halfPixel * (last.axisDistance - travel)) continue;
        }
        this.#drawn.set(entity, { time: now, axisDistance: nearestAxis(entity, time) });
      } else {
        this.#drawn.delete(entity);
      }
      due.push(item);
    }
    if (due.length === 0) return true;
    internals._items = { values: due };
    try {
      return super.update(time);
    } finally {
      internals._items = all;
      due.length = 0;
    }
  }

  override destroy(): void {
    this.#remove();
    this.#drawn.clear();
    super.destroy();
  }
}
