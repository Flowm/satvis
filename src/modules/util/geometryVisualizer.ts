import type { BoundingSphere, JulianDate } from "@cesium/core";
import { BoundingSphereState, type Entity, type EntityCollection, type GeometryVisualizer, type PolylineVisualizer } from "@cesium/engine";

const separate = new WeakSet<Entity>();

/** Each satellite component has its own entity, so these never acquire geometry or a polyline. */
export function withoutGeometry(entity: Entity): Entity {
  separate.add(entity);
  return entity;
}

/** Cesium omits both methods from the declarations of these two visualizers. */
interface GeometryMethods {
  _onCollectionChanged(collection: EntityCollection, added: Entity[], removed: Entity[]): void;
  getBoundingSphere(entity: Entity, result: BoundingSphere): number;
}

function needsGeometry(entity: Entity): boolean {
  return !separate.has(entity);
}

/**
 * GeometryVisualizer builds ten updaters per entity, even for a point. PolylineVisualizer
 * builds one more. Keep the original listeners for any source already populated at startup.
 */
export function geometryVisualizer(visualizer: GeometryVisualizer | PolylineVisualizer, collection: EntityCollection) {
  const methods = visualizer as unknown as GeometryMethods;
  const event = collection.collectionChanged;
  if (collection.values.length || !methods._onCollectionChanged || !event.removeEventListener(methods._onCollectionChanged, visualizer)) {
    return visualizer;
  }
  const remove = event.addEventListener((source, added, removed) => {
    if (!added.some(needsGeometry) && !removed.some(needsGeometry)) return;
    methods._onCollectionChanged(source, added.filter(needsGeometry), removed.filter(needsGeometry));
  });
  return {
    update: (time: JulianDate) => visualizer.update(time),
    isDestroyed: () => visualizer.isDestroyed(),
    getBoundingSphere: (entity: Entity, result: BoundingSphere) => (separate.has(entity) ? BoundingSphereState.FAILED : methods.getBoundingSphere(entity, result)),
    destroy() {
      remove();
      visualizer.destroy();
    },
  };
}
