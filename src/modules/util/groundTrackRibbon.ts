// A ground track as a ribbon over the sub-satellite points, every vertex stamped with
// its time, so a shader can clip the drawn stretch to the clock (GroundTrackBatch).

import { BoundingSphere, Cartesian3, ComponentDatatype, Ellipsoid, Geometry, GeometryAttribute, type GeometryAttributes, Math as CesiumMath, PrimitiveType } from "@cesium/core";

/**
 * Metres above the ellipsoid. A 200 km edge sags 0.8 km below its ends, and Cesium's
 * depth plane hides what dips under the ellipsoid.
 */
export const RIBBON_HEIGHT_METERS = 3000;

/** The longest edge, along or across the track. Metres. */
export const RIBBON_EDGE_METERS = 200_000;

/** Under a metre apart, two sub-satellite points have no direction between them. */
const MIN_STEP_METERS = 1;

/** The name the shader reads the vertex times by. */
export const TRACK_SECONDS_ATTRIBUTE = "trackSeconds";

/** How far the ribbon reaches either side of the ground track. */
export interface RibbonSwath {
  /** To the right of the flight direction, metres. */
  starboardMeters: number;
  /** To the left, metres. */
  portMeters: number;
}

const RADII = Ellipsoid.WGS84.radii;
const SQUARED_X = 1 / (RADII.x * RADII.x);
const SQUARED_Y = 1 / (RADII.y * RADII.y);
const SQUARED_Z = 1 / (RADII.z * RADII.z);

/** Cesium's `Ellipsoid.scaleToGeodeticSurface` on WGS84, written into `out` at `at`; false at the centre. */
function toSurface(x: number, y: number, z: number, out: Float64Array, at: number): boolean {
  const x2 = x * x * SQUARED_X;
  const y2 = y * y * SQUARED_Y;
  const z2 = z * z * SQUARED_Z;
  const squaredNorm = x2 + y2 + z2;
  const ratio = Math.sqrt(1 / squaredNorm);
  if (squaredNorm < CesiumMath.EPSILON1) {
    if (!Number.isFinite(ratio)) {
      return false;
    }
    out[at] = x * ratio;
    out[at + 1] = y * ratio;
    out[at + 2] = z * ratio;
    return true;
  }
  const gradientX = x * ratio * SQUARED_X * 2;
  const gradientY = y * ratio * SQUARED_Y * 2;
  const gradientZ = z * ratio * SQUARED_Z * 2;
  let lambda = ((1 - ratio) * Math.sqrt(x * x + y * y + z * z)) / (0.5 * Math.sqrt(gradientX * gradientX + gradientY * gradientY + gradientZ * gradientZ));
  let correction = 0;
  let multiplierX: number;
  let multiplierY: number;
  let multiplierZ: number;
  let func: number;
  do {
    lambda -= correction;
    multiplierX = 1 / (1 + lambda * SQUARED_X);
    multiplierY = 1 / (1 + lambda * SQUARED_Y);
    multiplierZ = 1 / (1 + lambda * SQUARED_Z);
    const squaredX = multiplierX * multiplierX;
    const squaredY = multiplierY * multiplierY;
    const squaredZ = multiplierZ * multiplierZ;
    func = x2 * squaredX + y2 * squaredY + z2 * squaredZ - 1;
    const denominator = x2 * squaredX * multiplierX * SQUARED_X + y2 * squaredY * multiplierY * SQUARED_Y + z2 * squaredZ * multiplierZ * SQUARED_Z;
    correction = func / (-2 * denominator);
  } while (Math.abs(func) > CesiumMath.EPSILON12);
  out[at] = x * multiplierX;
  out[at + 1] = y * multiplierY;
  out[at + 2] = z * multiplierZ;
  return true;
}

/** The centre line: sub-satellite points, at most `RIBBON_EDGE_METERS` apart, packed, and their times. */
interface CentreLine {
  points: Float64Array;
  seconds: Float64Array;
  rows: number;
}

/**
 * `seconds` is per position and ascending, from an epoch the caller keeps; float32 on
 * the GPU, so keep it within a few thousand seconds. Undefined below two distinct
 * sub-satellite points: a geometry without a bounding sphere stops Cesium's render
 * loop (see `drawablePositions`).
 */
export function groundTrackRibbon(seconds: readonly number[], positions: readonly Cartesian3[], swath: RibbonSwath): Geometry | undefined {
  const { points, seconds: rowSeconds, rows } = centreLine(seconds, positions);
  if (rows < 2) {
    return undefined;
  }
  const width = swath.starboardMeters + swath.portMeters;
  const columns = Math.max(1, Math.ceil(width / RIBBON_EDGE_METERS));
  const perRow = columns + 1;

  const vertexPositions = new Float64Array(rows * perRow * 3);
  const vertexSeconds = new Float32Array(rows * perRow);
  let minX = Infinity;
  let minY = Infinity;
  let minZ = Infinity;
  let maxX = -Infinity;
  let maxY = -Infinity;
  let maxZ = -Infinity;
  for (let row = 0; row < rows; row += 1) {
    const here = row * 3;
    const next = Math.min(row + 1, rows - 1) * 3;
    const previous = Math.max(row - 1, 0) * 3;
    const hereX = points[here]!;
    const hereY = points[here + 1]!;
    const hereZ = points[here + 2]!;
    const tangentX = points[next]! - points[previous]!;
    const tangentY = points[next + 1]! - points[previous + 1]!;
    const tangentZ = points[next + 2]! - points[previous + 2]!;
    let upX = hereX * SQUARED_X;
    let upY = hereY * SQUARED_Y;
    let upZ = hereZ * SQUARED_Z;
    const upLength = Math.sqrt(upX * upX + upY * upY + upZ * upZ);
    upX /= upLength;
    upY /= upLength;
    upZ /= upLength;
    let starboardX = tangentY * upZ - tangentZ * upY;
    let starboardY = tangentZ * upX - tangentX * upZ;
    let starboardZ = tangentX * upY - tangentY * upX;
    let length = Math.sqrt(starboardX * starboardX + starboardY * starboardY + starboardZ * starboardZ);
    starboardX /= length;
    starboardY /= length;
    starboardZ /= length;
    // Across the track along a great circle, so a wide swath bends with the Earth.
    const radius = Math.sqrt(hereX * hereX + hereY * hereY + hereZ * hereZ);
    const radialX = hereX / radius;
    const radialY = hereY / radius;
    const radialZ = hereZ / radius;
    const along = starboardX * radialX + starboardY * radialY + starboardZ * radialZ;
    starboardX -= radialX * along;
    starboardY -= radialY * along;
    starboardZ -= radialZ * along;
    length = Math.sqrt(starboardX * starboardX + starboardY * starboardY + starboardZ * starboardZ);
    starboardX /= length;
    starboardY /= length;
    starboardZ /= length;
    for (let column = 0; column < perRow; column += 1) {
      const angle = (-swath.portMeters + (column * width) / columns) / radius;
      const cos = Math.cos(angle) * radius;
      const sin = Math.sin(angle) * radius;
      const vertex = row * perRow + column;
      const at = vertex * 3;
      toSurface(radialX * cos + starboardX * sin, radialY * cos + starboardY * sin, radialZ * cos + starboardZ * sin, vertexPositions, at);
      const surfaceX = vertexPositions[at]!;
      const surfaceY = vertexPositions[at + 1]!;
      const surfaceZ = vertexPositions[at + 2]!;
      const normalX = surfaceX * SQUARED_X;
      const normalY = surfaceY * SQUARED_Y;
      const normalZ = surfaceZ * SQUARED_Z;
      const lift = RIBBON_HEIGHT_METERS / Math.sqrt(normalX * normalX + normalY * normalY + normalZ * normalZ);
      const x = surfaceX + normalX * lift;
      const y = surfaceY + normalY * lift;
      const z = surfaceZ + normalZ * lift;
      vertexPositions[at] = x;
      vertexPositions[at + 1] = y;
      vertexPositions[at + 2] = z;
      vertexSeconds[vertex] = rowSeconds[row]!;
      minX = Math.min(minX, x);
      minY = Math.min(minY, y);
      minZ = Math.min(minZ, z);
      maxX = Math.max(maxX, x);
      maxY = Math.max(maxY, y);
      maxZ = Math.max(maxZ, z);
    }
  }

  const indices = rows * perRow > 0xffff ? new Uint32Array((rows - 1) * columns * 6) : new Uint16Array((rows - 1) * columns * 6);
  let at = 0;
  for (let row = 0; row < rows - 1; row += 1) {
    for (let column = 0; column < columns; column += 1) {
      const a = row * perRow + column;
      const b = a + perRow;
      indices[at++] = a;
      indices[at++] = b;
      indices[at++] = a + 1;
      indices[at++] = a + 1;
      indices[at++] = b;
      indices[at++] = b + 1;
    }
  }

  return new Geometry({
    attributes: {
      position: new GeometryAttribute({ componentDatatype: ComponentDatatype.DOUBLE, componentsPerAttribute: 3, values: vertexPositions }),
      [TRACK_SECONDS_ATTRIBUTE]: new GeometryAttribute({ componentDatatype: ComponentDatatype.FLOAT, componentsPerAttribute: 1, values: vertexSeconds }),
    } as unknown as GeometryAttributes,
    indices,
    primitiveType: PrimitiveType.TRIANGLES,
    boundingSphere: enclosingSphere(vertexPositions, minX, minY, minZ, maxX, maxY, maxZ),
  });
}

/**
 * Centred on the vertices' box, against `BoundingSphere.fromVertices`' Ritter sphere:
 * a little looser, and a cut of 5,000 ribbons spent 230 ms on that one.
 */
function enclosingSphere(values: Float64Array, minX: number, minY: number, minZ: number, maxX: number, maxY: number, maxZ: number): BoundingSphere {
  const centreX = (minX + maxX) / 2;
  const centreY = (minY + maxY) / 2;
  const centreZ = (minZ + maxZ) / 2;
  let farthest = 0;
  for (let at = 0; at < values.length; at += 3) {
    const dx = values[at]! - centreX;
    const dy = values[at + 1]! - centreY;
    const dz = values[at + 2]! - centreZ;
    farthest = Math.max(farthest, dx * dx + dy * dy + dz * dz);
  }
  return new BoundingSphere(new Cartesian3(centreX, centreY, centreZ), Math.sqrt(farthest));
}

/** Scratch for the sub-satellite points, grown as needed. */
let subpoints = new Float64Array(0);

function centreLine(seconds: readonly number[], positions: readonly Cartesian3[]): CentreLine {
  if (subpoints.length < positions.length * 3) {
    subpoints = new Float64Array(positions.length * 3);
  }
  const times: number[] = [];
  let count = 0;
  for (let index = 0; index < positions.length; index += 1) {
    const position = positions[index]!;
    const at = count * 3;
    if (!toSurface(position.x, position.y, position.z, subpoints, at)) {
      continue;
    }
    if (count > 0) {
      const dx = subpoints[at]! - subpoints[at - 3]!;
      const dy = subpoints[at + 1]! - subpoints[at - 2]!;
      const dz = subpoints[at + 2]! - subpoints[at - 1]!;
      if (Math.sqrt(dx * dx + dy * dy + dz * dz) < MIN_STEP_METERS) {
        continue;
      }
    }
    times.push(seconds[index]!);
    count += 1;
  }

  let rows = count > 1 ? 1 : 0;
  for (let index = 0; index < count - 1; index += 1) {
    rows += Math.ceil(distance(subpoints, index * 3, index * 3 + 3) / RIBBON_EDGE_METERS);
  }
  const points = new Float64Array(rows * 3);
  const pointSeconds = new Float64Array(rows);
  let row = 0;
  for (let index = 0; index < count - 1; index += 1) {
    const from = index * 3;
    const to = from + 3;
    const steps = Math.ceil(distance(subpoints, from, to) / RIBBON_EDGE_METERS);
    for (let step = 0; step < steps; step += 1) {
      const share = step / steps;
      const x = subpoints[from]! + share * (subpoints[to]! - subpoints[from]!);
      const y = subpoints[from + 1]! + share * (subpoints[to + 1]! - subpoints[from + 1]!);
      const z = subpoints[from + 2]! + share * (subpoints[to + 2]! - subpoints[from + 2]!);
      if (!toSurface(x, y, z, points, row * 3)) {
        points[row * 3] = x;
        points[row * 3 + 1] = y;
        points[row * 3 + 2] = z;
      }
      pointSeconds[row] = times[index]! + share * (times[index + 1]! - times[index]!);
      row += 1;
    }
  }
  if (count > 1) {
    const last = (count - 1) * 3;
    points[row * 3] = subpoints[last]!;
    points[row * 3 + 1] = subpoints[last + 1]!;
    points[row * 3 + 2] = subpoints[last + 2]!;
    pointSeconds[row] = times[count - 1]!;
  }
  return { points, seconds: pointSeconds, rows };
}

/** Between two packed points of `values`. */
function distance(values: Float64Array, a: number, b: number): number {
  const dx = values[b]! - values[a]!;
  const dy = values[b + 1]! - values[a + 1]!;
  const dz = values[b + 2]! - values[a + 2]!;
  return Math.sqrt(dx * dx + dy * dy + dz * dz);
}
