import { Cartesian3, GeographicProjection, JulianDate, OrthographicOffCenterFrustum } from "@cesium/core";
import { Entity, EntityCollection, PathGraphics, type PolylineCollection, PrimitiveCollection, SampledPositionProperty, type Scene, SceneMode } from "@cesium/engine";
import { afterEach, beforeEach, describe, expect, test, vi } from "vitest";

import { MapPathVisualizer, satellitePath } from "./MapPathVisualizer";

const start = JulianDate.fromIso8601("2026-10-05T12:00:00Z");
const at = (seconds: number) => JulianDate.addSeconds(start, seconds, new JulianDate());

beforeEach(() => {
  // Cesium checks every material uniform against the browser's image types.
  for (const type of ["HTMLCanvasElement", "HTMLImageElement", "ImageBitmap", "OffscreenCanvas"]) {
    vi.stubGlobal(type, vi.fn());
  }
});

afterEach(() => {
  vi.unstubAllGlobals();
});

function world() {
  const primitives = new PrimitiveCollection();
  const frustum = new OrthographicOffCenterFrustum({ left: -1e6, right: 1e6 });
  const scene = { primitives, mode: SceneMode.SCENE2D, mapProjection: new GeographicProjection(), camera: { frustum }, drawingBufferWidth: 1000 };
  const entities = new EntityCollection();
  const visualizer = new MapPathVisualizer(scene as unknown as Scene, entities);
  const add = (tracked = () => false, axis = 7e6) => {
    const position = new SampledPositionProperty();
    for (const second of [-100, 0, 100]) {
      position.addSample(at(second), new Cartesian3(axis, second * 1000, axis < 1e6 ? 7e6 : 0));
    }
    const entity = new Entity({ position, path: new PathGraphics({ leadTime: 10, trailTime: 10 }) });
    entities.add(satellitePath(entity, 1, tracked));
    return { entity, position };
  };
  const line = (index = 0) => (primitives.get(0) as PolylineCollection).get(index);
  return { scene, add, entities, visualizer, line, update: (seconds: number) => visualizer.update(at(seconds)) };
}

describe("MapPathVisualizer", () => {
  test("reuses the projected line until a half pixel, including after a reversal or zoom", () => {
    const { add, line, scene, update } = world();
    add();
    update(0);
    const original = line().positions;
    update(0.5);
    expect(line().positions).toBe(original);
    update(-0.5);
    expect(line().positions).toBe(original);
    scene.drawingBufferWidth *= 4;
    update(-0.5);
    expect(line().positions[0]!.y).toBeCloseTo(-10500);
    update(10);
    expect(line().positions[0]!.y).toBeCloseTo(0);
  });

  test("updates the tracked and near-polar paths independently", () => {
    const { add, line, update } = world();
    add();
    add(() => true);
    add(() => false, 100000);
    update(0);
    const original = line().positions;
    update(0.1);
    expect(line().positions).toBe(original);
    expect(line(1).positions[0]!.y).toBeCloseTo(-9900);
    expect(line(2).positions[0]!.y).toBeCloseTo(-9900);
  });

  test("brings nearby updates forward together, even with a clock that reuses its date", () => {
    const { add, line, visualizer } = world();
    add();
    add(() => false, 6e6);
    const time = at(0);
    visualizer.update(time);
    JulianDate.addSeconds(time, 0.9, time);
    visualizer.update(time);
    expect(line().positions[0]!.y).toBeCloseTo(-9100);
    expect(line(1).positions[0]!.y).toBeCloseTo(-9100);
  });

  test("keeps a path current as soon as its satellite is tracked", () => {
    const { add, line, update } = world();
    let tracked = false;
    add(() => tracked);
    update(0);
    tracked = true;
    update(0.1);
    expect(line().positions[0]!.y).toBeCloseTo(-9900);
    tracked = false;
    update(0.2);
    expect(line().positions[0]!.y).toBeCloseTo(-9800);
  });

  test("reuses a forward-only orbit track while Cesium updates an unrelated path", () => {
    const { add, line, update, entities } = world();
    const { entity, position } = add();
    entity.path = new PathGraphics({ trailTime: 0, leadTime: 10 });
    entities.add(new Entity({ position, path: entity.path }));
    update(0);
    const original = line().positions;
    update(0.1);
    expect(line().positions).toBe(original);
    expect(line(1).positions[0]!.y).toBeCloseTo(100);
    update(2);
    expect(line().positions[0]!.y).toBeCloseTo(2000);
  });

  test("applies a refill and removal while paused and releases the collection", () => {
    const { add, line, update, entities, scene, visualizer } = world();
    const { position, entity } = add();
    update(0);
    position.addSample(at(0), new Cartesian3(7e6, 250, 0));
    update(0);
    expect(line().positions.some((p) => p.y === 250)).toBe(true);
    entities.remove(entity);
    update(0);
    expect(scene.primitives.length).toBe(0);
    visualizer.destroy();
    expect(entities.collectionChanged.numberOfListeners).toBe(0);
  });

  test("leaves other scene modes to Cesium", () => {
    const { scene, add, update, line } = world();
    add();
    update(0);
    scene.mode = SceneMode.COLUMBUS_VIEW;
    update(0.1);
    expect(line().positions[0]!.y).toBeCloseTo(-9900);
    scene.mode = SceneMode.SCENE2D;
    update(0.2);
    expect(line().positions[0]!.y).toBeCloseTo(-9800);
  });
});
