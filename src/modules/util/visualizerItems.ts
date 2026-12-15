import type { Entity, LabelVisualizer, PathVisualizer, PointVisualizer } from "@cesium/engine";

interface Item {
  entity: Entity;
}

/**
 * Cesium's AssociativeArray searches and splices its array on every removal. These
 * visualizers need the array only at frame time, in insertion order for picking.
 */
export function indexVisualizerItems(visualizer: PointVisualizer | LabelVisualizer | PathVisualizer): void {
  const internal = visualizer as unknown as { _items: { values: Item[] } };
  const items = new Map<string, Item>();
  for (const item of internal._items.values) items.set(item.entity.id, item);
  let ordered: Item[] | undefined;
  const index = {
    contains: (id: string) => items.has(id),
    get: (id: string) => items.get(id),
    set(id: string, item: Item) {
      items.set(id, item);
      ordered = undefined;
    },
    remove(id: string) {
      const removed = items.delete(id);
      if (removed) ordered = undefined;
      return removed;
    },
    get values() {
      return (ordered ??= [...items.values()]);
    },
  };
  internal._items = index;
}
