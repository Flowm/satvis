import { BoundingSphere, Cartesian3, JulianDate } from "@cesium/core";
import { Entity, EntityCollection, GeometryVisualizer, PolylineVisualizer, PrimitiveCollection, type Scene } from "@cesium/engine";
import { expect, test } from "vitest";

import { geometryVisualizer, withoutGeometry } from "./geometryVisualizer";

const time = JulianDate.fromIso8601("2026-10-05T12:00:00Z");

for (const Visualizer of [GeometryVisualizer, PolylineVisualizer]) {
  test(`${Visualizer.name} skips satellite points but follows other entities in the same change`, () => {
    const scene = { primitives: new PrimitiveCollection(), groundPrimitives: new PrimitiveCollection(), frameState: { context: {} } } as unknown as Scene;
    const entities = new EntityCollection();
    const visualizer = geometryVisualizer(new Visualizer(scene, entities), entities);
    const point = withoutGeometry(new Entity({ position: new Cartesian3(7e6, 0, 0), point: { pixelSize: 4 } }));
    const link = new Entity({ polyline: { positions: [new Cartesian3(7e6, 0, 0), new Cartesian3(0, 7e6, 0)] } });
    entities.suspendEvents();
    entities.add(point);
    entities.add(link);
    entities.resumeEvents();
    const listeners = point.definitionChanged.numberOfListeners;
    const links = link.definitionChanged.numberOfListeners;
    visualizer.update(time);
    expect(point.definitionChanged.numberOfListeners).toBe(listeners);
    expect(link.definitionChanged.numberOfListeners).toBeGreaterThan(links);
    expect((visualizer as { getBoundingSphere(entity: Entity, sphere: BoundingSphere): number }).getBoundingSphere(point, new BoundingSphere())).toBe(2);

    entities.removeAll();
    visualizer.update(time);
    expect(link.definitionChanged.numberOfListeners).toBe(0);
    visualizer.destroy();
    expect(entities.collectionChanged.numberOfListeners).toBe(0);
  });
}
