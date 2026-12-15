// Cesium's geometry constructors drop consecutive duplicates (`arrayRemoveDuplicates`)
// and return `undefined` below two positions, but the instance stays in the batch:
// `recomputeBoundingSpheres` then dereferences the missing bounding sphere inside
// `Scene.render`, which stops the render loop for the session. So every line is built
// from positions that went through `drawablePositions`, and only from at least
// `MIN_DRAWABLE_POSITIONS` of them; the ground track's ribbon has its own guard
// (`groundTrackRibbon`).

import { Cartesian3, Math as CesiumMath } from "@cesium/core";

/**
 * Matches `arrayRemoveDuplicates`: consecutive-only, with the relative `EPSILON10`
 * (about a millimetre at Earth radius).
 */
export function drawablePositions(positions: readonly (Cartesian3 | undefined)[], head?: Cartesian3): Cartesian3[] {
  const kept: Cartesian3[] = head ? [head] : [];
  for (const position of positions) {
    // A hole outside the sampled window: an `undefined` position throws in Cesium's geometry worker.
    if (!position) {
      continue;
    }
    const previous = kept[kept.length - 1];
    if (previous && Cartesian3.equalsEpsilon(previous, position, CesiumMath.EPSILON10)) {
      continue;
    }
    kept.push(position);
  }
  return kept;
}

/** Cesium builds a line from no fewer distinct positions. */
export const MIN_DRAWABLE_POSITIONS = 2;

/** `positions` as Cesium keeps them, or undefined when it would build nothing from them. */
export function drawable(positions: readonly (Cartesian3 | undefined)[]): Cartesian3[] | undefined {
  const kept = drawablePositions(positions);
  return kept.length >= MIN_DRAWABLE_POSITIONS ? kept : undefined;
}
