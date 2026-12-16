// The ribbon's vertices as Cesium's Cartesian3 and Ellipsoid helpers cut them, before
// `groundTrackRibbon` did it in plain numbers: its test holds the fast version to this.

import { Cartesian3, Ellipsoid } from "@cesium/core";

import { RIBBON_EDGE_METERS, RIBBON_HEIGHT_METERS, type RibbonSwath } from "./groundTrackRibbon";

/** Under a metre apart, two sub-satellite points have no direction between them. */
const MIN_STEP_METERS = 1;

/** Each vertex's position, packed, and its time; empty below two distinct sub-satellite points. */
export function referenceRibbonVertices(seconds: readonly number[], positions: readonly Cartesian3[], swath: RibbonSwath): { positions: number[]; seconds: number[] } {
  const ellipsoid = Ellipsoid.WGS84;
  const centre = centreLine(seconds, positions, ellipsoid);
  const rows = centre.points.length;
  if (rows < 2) {
    return { positions: [], seconds: [] };
  }
  const width = swath.starboardMeters + swath.portMeters;
  const columns = Math.max(1, Math.ceil(width / RIBBON_EDGE_METERS));
  const vertexPositions: number[] = [];
  const vertexSeconds: number[] = [];
  for (let row = 0; row < rows; row += 1) {
    const here = centre.points[row]!;
    const tangent = Cartesian3.subtract(centre.points[Math.min(row + 1, rows - 1)]!, centre.points[Math.max(row - 1, 0)]!, new Cartesian3());
    const up = ellipsoid.geodeticSurfaceNormal(here, new Cartesian3());
    const starboard = Cartesian3.normalize(Cartesian3.cross(tangent, up, new Cartesian3()), new Cartesian3());
    const radius = Cartesian3.magnitude(here);
    const radial = Cartesian3.normalize(here, new Cartesian3());
    Cartesian3.normalize(Cartesian3.subtract(starboard, Cartesian3.multiplyByScalar(radial, Cartesian3.dot(starboard, radial), new Cartesian3()), starboard), starboard);
    for (let column = 0; column <= columns; column += 1) {
      const angle = (-swath.portMeters + (column * width) / columns) / radius;
      const point = Cartesian3.add(
        Cartesian3.multiplyByScalar(radial, Math.cos(angle) * radius, new Cartesian3()),
        Cartesian3.multiplyByScalar(starboard, Math.sin(angle) * radius, new Cartesian3()),
        new Cartesian3(),
      );
      ellipsoid.scaleToGeodeticSurface(point, point);
      Cartesian3.add(point, Cartesian3.multiplyByScalar(ellipsoid.geodeticSurfaceNormal(point, new Cartesian3()), RIBBON_HEIGHT_METERS, new Cartesian3()), point);
      vertexPositions.push(point.x, point.y, point.z);
      vertexSeconds.push(centre.seconds[row]!);
    }
  }
  return { positions: vertexPositions, seconds: vertexSeconds };
}

/** The sub-satellite points, at most `RIBBON_EDGE_METERS` apart, and their times. */
function centreLine(seconds: readonly number[], positions: readonly Cartesian3[], ellipsoid: Ellipsoid): { points: Cartesian3[]; seconds: number[] } {
  const subpoints: Cartesian3[] = [];
  const times: number[] = [];
  for (const [index, position] of positions.entries()) {
    const subpoint = ellipsoid.scaleToGeodeticSurface(position, new Cartesian3());
    const previous = subpoints.at(-1);
    if (!subpoint || (previous && Cartesian3.distance(previous, subpoint) < MIN_STEP_METERS)) {
      continue;
    }
    subpoints.push(subpoint);
    times.push(seconds[index]!);
  }
  const points: Cartesian3[] = [];
  const pointSeconds: number[] = [];
  for (let index = 0; index < subpoints.length - 1; index += 1) {
    const from = subpoints[index]!;
    const to = subpoints[index + 1]!;
    const steps = Math.ceil(Cartesian3.distance(from, to) / RIBBON_EDGE_METERS);
    for (let step = 0; step < steps; step += 1) {
      const share = step / steps;
      const between = Cartesian3.lerp(from, to, share, new Cartesian3());
      points.push(ellipsoid.scaleToGeodeticSurface(between, between) ?? between);
      pointSeconds.push(times[index]! + share * (times[index + 1]! - times[index]!));
    }
  }
  if (subpoints.length > 1) {
    points.push(subpoints.at(-1)!);
    pointSeconds.push(times.at(-1)!);
  }
  return { points, seconds: pointSeconds };
}
