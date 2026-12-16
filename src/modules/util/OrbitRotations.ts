import { Cartesian3, JulianDate, Matrix3 } from "@cesium/core";
import { Transforms } from "@cesium/engine";

/** Seconds. Four rotations 30 seconds apart cover one interval. */
const SPAN = 90;
const PER_DAY = 86400 / SPAN;

/** A power of two covering just over two days. The full index distinguishes slots reused after a clock jump. */
const SLOTS = 2048;

interface Segment {
  index: number;
  uses: number;
  coefficients?: Float64Array;
}

function evaluate(c: Float64Array, t: number, i: number): number {
  return ((c[i + 27]! * t + c[i + 18]!) * t + c[i + 9]!) * t + c[i]!;
}

/**
 * The fixed-to-ICRF rotation depends only on time. Thousands of orbit lines
 * sample the same hours, but on slightly different grids. Interpolate each
 * matrix entry for the batched lines only. The tracked path stays exact.
 */
export class OrbitRotations {
  readonly #segments = Array.from<Segment | undefined>({ length: SLOTS });
  readonly #date = new JulianDate();
  readonly #rotation = new Matrix3();

  /** Rotates in place at `seconds` after `start`. False until Cesium can supply the rotation. */
  rotate(start: JulianDate, seconds: number, position: Cartesian3): boolean {
    const withinDay = (start.secondsOfDay + seconds) / SPAN;
    const interval = Math.floor(withinDay);
    const index = start.dayNumber * PER_DAY + interval;
    const slot = index & (SLOTS - 1);
    let segment = this.#segments[slot];
    if (segment?.index !== index) {
      segment = { index, uses: 0 };
      this.#segments[slot] = segment;
    }
    // A lone orbit may visit each interval only once. Defer the four
    // transforms until the interval sees repeated use.
    if (!segment.coefficients && ++segment.uses === 4) {
      segment.coefficients = this.#fit(start, interval);
      segment.uses = 0;
    }
    if (!segment.coefficients) {
      const time = JulianDate.addSeconds(start, seconds, this.#date);
      const exact = Transforms.computeFixedToIcrfMatrix(time, this.#rotation);
      if (!exact) return false;
      Matrix3.multiplyByVector(exact, position, position);
      return true;
    }
    const t = (withinDay - interval) * 3;
    const c = segment.coefficients;
    const { x, y, z } = position;
    position.x = evaluate(c, t, 0) * x + evaluate(c, t, 3) * y + evaluate(c, t, 6) * z;
    position.y = evaluate(c, t, 1) * x + evaluate(c, t, 4) * y + evaluate(c, t, 7) * z;
    position.z = evaluate(c, t, 2) * x + evaluate(c, t, 5) * y + evaluate(c, t, 8) * z;
    return true;
  }

  #fit(time: JulianDate, interval: number): Float64Array | undefined {
    const date = JulianDate.addSeconds(time, interval * SPAN - time.secondsOfDay, this.#date);
    const leap = JulianDate.computeTaiMinusUtc(date);
    const a = Transforms.computeFixedToIcrfMatrix(date);
    if (!a) return undefined;
    const b = Transforms.computeFixedToIcrfMatrix(JulianDate.addSeconds(date, SPAN / 3, date));
    const c = Transforms.computeFixedToIcrfMatrix(JulianDate.addSeconds(date, SPAN / 3, date));
    const d = Transforms.computeFixedToIcrfMatrix(JulianDate.addSeconds(date, SPAN / 3, date));
    // UTC can step inside an interval. Missing IAU data can arrive later.
    if (!b || !c || !d || leap !== JulianDate.computeTaiMinusUtc(date)) return undefined;
    const coefficients = new Float64Array(36);
    // Cubic through the four values at t = 0, 1, 2 and 3.
    for (let i = 0; i < 9; i++) {
      const first = b[i]! - a[i]!;
      const second = c[i]! - b[i]! - first;
      const third = d[i]! - 2 * c[i]! + b[i]! - second;
      coefficients[i] = a[i]!;
      coefficients[i + 9] = first - second / 2 + third / 3;
      coefficients[i + 18] = (second - third) / 2;
      coefficients[i + 27] = third / 6;
    }
    return coefficients;
  }
}
