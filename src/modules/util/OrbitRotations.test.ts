import { readFileSync } from "node:fs";

import { Cartesian3, JulianDate, Matrix3 } from "@cesium/core";
import { Transforms } from "@cesium/engine";
import { afterEach, describe, expect, test, vi } from "vitest";

import { OrbitRotations } from "./OrbitRotations";

afterEach(() => {
  vi.restoreAllMocks();
});

describe("OrbitRotations", () => {
  test("agrees with Cesium within a millimetre at GEO across days, cache wraps and a leap second", () => {
    // Node cannot fetch the IAU files. Load the same chunks Cesium requests in the browser.
    const iau = (Transforms as unknown as { iau2006XysData: { _updateChunkData(index: number, data: unknown): void } }).iau2006XysData;
    for (const i of [15, 18]) {
      const file = new URL(`../../../node_modules/@cesium/engine/Source/Assets/IAU2006_XYS/IAU2006_XYS_${i}.json`, import.meta.url);
      iau._updateChunkData(i, JSON.parse(readFileSync(file, "utf8")));
    }
    const rotations = new OrbitRotations();
    let worst = 0;
    const check = (start: JulianDate, seconds: number) => {
      const time = JulianDate.addSeconds(start, seconds, new JulianDate());
      const initial = new Cartesian3(37_000_000, -18_000_000, 9_000_000);
      const expected = Matrix3.multiplyByVector(Transforms.computeFixedToIcrfMatrix(time)!, initial, new Cartesian3());
      if (!rotations.rotate(start, seconds, initial)) throw Error("missing IAU data");
      worst = Math.max(worst, Cartesian3.distance(initial, expected));
    };
    const leap = JulianDate.fromIso8601("2016-12-31T23:59:58Z");
    for (const seconds of [0, 1.9, 2, 2.1, 2.99, 3, 3.1, 50]) check(leap, seconds);
    const start = JulianDate.fromIso8601("2026-10-05T11:57:10Z");
    for (let i = 0; i < 60000; i++) check(start, i * 7.123);
    check(start, 1);

    expect(worst).toBeLessThan(0.001);
  });

  test("shares rotations across samples and retries after the IAU data arrives", () => {
    const rotations = new OrbitRotations();
    const time = JulianDate.fromIso8601("2026-10-05T12:00:00Z");
    const transform = vi.spyOn(Transforms, "computeFixedToIcrfMatrix").mockReturnValue(undefined);
    const position = new Cartesian3(1, 2, 3);
    for (let i = 0; i < 5; i++) expect(rotations.rotate(time, i, position)).toBe(false);
    transform.mockImplementation(() => Matrix3.clone(Matrix3.IDENTITY));
    for (let i = 5; i < 10; i++) expect(rotations.rotate(time, i, position)).toBe(true);
    transform.mockClear();
    for (let i = 10; i < 30; i++) expect(rotations.rotate(time, i, position)).toBe(true);
    expect(transform).not.toHaveBeenCalled();
    expect(position).toEqual(new Cartesian3(1, 2, 3));
  });
});
