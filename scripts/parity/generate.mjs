#!/usr/bin/env node
// Write the parity fixtures the native app's tests are held to
// (docs/adr/0009-native-ios-app.md): what the web app's own code answers for the
// element sets in parity-input.json, and the axes Cesium tracks them in
// (tracking-frames.json, for SatvisRender). Also write the tables the native app reads
// as they are rather than keeping a copy of its own: the SATCAT and GCAT code labels,
// the external links and the url parameters a bookmark keeps. Never edit any output by hand; CI checks that rerunning
// this changes nothing.
//
// The web code is loaded through Vite's module runner, because its imports are
// extensionless TypeScript that plain node cannot resolve.

// The pass presentation formats dates, which works in local time.
process.env.TZ = "UTC";

import fs from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";

import * as satellitejs from "satellite.js";
import { createServer, createServerModuleRunner } from "vite";
import { parse as parseYaml } from "yaml";

const repoRoot = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "../..");
const fixtureDir = path.join(repoRoot, "ios/SatvisKit/Tests/SatvisCoreTests/Fixtures");
const inputPath = path.join(fixtureDir, "parity-input.json");
const outputPath = path.join(fixtureDir, "parity.json");
const tablesPath = path.join(repoRoot, "ios/SatvisKit/Sources/SatvisCore/Shared/web-tables.json");
const trackingFramesPath = path.join(repoRoot, "ios/SatvisKit/Tests/SatvisRenderTests/Fixtures/tracking-frames.json");
const frameSummariesPath = path.join(repoRoot, "ios/SatvisKit/Tests/SatvisRenderTests/Fixtures/frame-summaries.json");
const sweepPath = path.join(repoRoot, "ios/SatvisKit/Tests/SatvisRenderTests/Fixtures/sweep.json");

const check = process.argv.includes("--check");

/** Compare in memory so local edits survive the same check CI runs. */
function fixture(file, contents) {
  const relative = path.relative(repoRoot, file);
  if (check) {
    if (!fs.existsSync(file) || fs.readFileSync(file, "utf8") !== contents) {
      console.error(`Stale or missing ${relative}. Run pnpm update-parity-fixtures.`);
      process.exitCode = 1;
    }
  } else {
    fs.mkdirSync(path.dirname(file), { recursive: true });
    fs.writeFileSync(file, contents);
    console.log(`Wrote ${relative}`);
  }
}

/** Containers this long or shorter, and those holding only plain values, are written on one line. */
const INLINE_JSON_LENGTH = 120;

/** JSON indented by two spaces, with short and flat containers kept on one line, so a recording does not take a line a frame nor a table row a line a column. */
function compactJson(value, indent = "") {
  const inline = JSON.stringify(value);
  if (value === null || typeof value !== "object" || inline.length <= INLINE_JSON_LENGTH || Object.values(value).every((item) => item === null || typeof item !== "object")) {
    return inline;
  }
  const inner = `${indent}  `;
  const items = Array.isArray(value)
    ? value.map((item) => `${inner}${compactJson(item, inner)}`)
    : Object.entries(value)
        .filter(([, item]) => item !== undefined)
        .map(([key, item]) => `${inner}${JSON.stringify(key)}: ${compactJson(item, inner)}`);
  const [open, close] = Array.isArray(value) ? ["[", "]"] : ["{", "}"];
  return items.length === 0 ? `${open}${close}` : `${open}\n${items.join(",\n")}\n${indent}${close}`;
}

const MS_PER_MINUTE = 60_000;
// Around each element set's epoch: back a day, the epoch, half an orbit or so,
// then out to the edge of what a pass window looks at.
const OFFSETS_MINUTES = [-1440, 0, 45, 1440, 4 * 1440];
// Hour-angle instants that probe the arithmetic: J2000 itself, both sides of a
// midnight, a leap second's neighbourhood, and the far future.
const HOUR_ANGLE_INSTANTS = [
  "2000-01-01T12:00:00.000Z",
  "2016-12-31T23:59:59.000Z",
  "2017-01-01T00:00:00.000Z",
  "2026-10-04T11:59:59.999Z",
  "2026-10-04T12:00:00.000Z",
  "2049-06-30T18:30:15.250Z",
];
// Pass prediction: a mid-latitude station with a name, a southern one known by its
// coordinates, and one far enough north to see every polar orbit.
const STATIONS = [
  { name: "Munich", latitude: 48.1351, longitude: 11.582 },
  { name: "", latitude: -33.9249, longitude: 18.4241 },
  { name: "Svalbard", latitude: 78.2232, longitude: 15.6267 },
];
const PASS_WINDOW_DAYS = 2;
// One footprint wider to starboard, so the side a station lies on decides.
const ASYMMETRIC_SWATH = { starboardKm: 900, portKm: 250 };
// The edges the base passes never reach (Orbit.test.ts has them too): a station
// abeam the ground track, km to starboard, under a swath it barely enters, and
// windows that open or close partway through an elevation pass. Of the ISS and
// METOP-C, at their first pass over Munich.
const NARROW_SWATHS = [
  { offsetKm: 0.5, swath: { starboardKm: 1, portKm: 1 } },
  { offsetKm: 28.5, swath: { starboardKm: 30, portKm: 30 } },
  { offsetKm: 2.5, swath: { starboardKm: 5, portKm: 100 } },
];
const EDGE_RECORDS = [0, 1];
const MEAN_EARTH_RADIUS_KM = 6371;

// Custom satellites (ADR 0014): one ISS element set, named MY ISS, in every format a
// paste may take, as customSatellites.test.ts has it, then each with what a check refuses.
const CUSTOM_LINE1 = "1 25544U 98067A   18342.69352573  .00002284  00000-0  41838-4 0  9992";
const CUSTOM_LINE2 = "2 25544  51.6407 229.0798 0005166 124.8351 329.3296 15.54069892145658";
const CUSTOM_OMM = {
  OBJECT_NAME: "MY ISS",
  OBJECT_ID: "1998-067A",
  EPOCH: "2018-12-08T16:38:40.623072",
  MEAN_MOTION: "15.54069892",
  ECCENTRICITY: "0.0005166",
  INCLINATION: "51.6407",
  RA_OF_ASC_NODE: "229.0798",
  ARG_OF_PERICENTER: "124.8351",
  MEAN_ANOMALY: "329.3296",
  NORAD_CAT_ID: "25544",
  BSTAR: "0.000041838",
  MEAN_MOTION_DOT: "0.00002284",
  MEAN_MOTION_DDOT: "0",
};
const customOmm = (fields) => JSON.stringify({ ...CUSTOM_OMM, ...fields });
const CUSTOM_CSV = `${Object.keys(CUSTOM_OMM).join(",")}\n${Object.values(CUSTOM_OMM).join(",")}`;
const CUSTOM_CSV_ROW = Object.values(CUSTOM_OMM).join(",");
const customXmlSegment = (name, epoch = CUSTOM_OMM.EPOCH) => `<segment>
<metadata><OBJECT_NAME>${name}</OBJECT_NAME><OBJECT_ID>1998-067A</OBJECT_ID><CENTER_NAME>EARTH</CENTER_NAME></metadata>
<data><meanElements><EPOCH>${epoch}</EPOCH><MEAN_MOTION units="rev/day">15.54069892</MEAN_MOTION><ECCENTRICITY>.0005166</ECCENTRICITY>
<INCLINATION units="deg">51.6407</INCLINATION><RA_OF_ASC_NODE>229.0798</RA_OF_ASC_NODE><ARG_OF_PERICENTER>124.8351</ARG_OF_PERICENTER>
<MEAN_ANOMALY>329.3296</MEAN_ANOMALY></meanElements><tleParameters><NORAD_CAT_ID>25544</NORAD_CAT_ID><BSTAR>.41838E-4</BSTAR>
<MEAN_MOTION_DOT>.2284E-4</MEAN_MOTION_DOT><MEAN_MOTION_DDOT>0</MEAN_MOTION_DDOT></tleParameters></data></segment>`;
const customXml = (...segments) => `<?xml version="1.0" encoding="UTF-8"?>
<ndm><omm id="CCSDS_OMM_VERS" version="2.0"><header><CREATION_DATE/><ORIGINATOR/></header><body>${segments.join("\n")}</body></omm></ndm>`;
const customKvn = (name, epoch = CUSTOM_OMM.EPOCH) => `CCSDS_OMM_VERS = 2.0
COMMENT made by hand
OBJECT_NAME = ${name}
OBJECT_ID = 1998-067A
EPOCH = ${epoch}
MEAN_MOTION = 15.54069892 [rev/day]
ECCENTRICITY = 0.0005166
INCLINATION = 51.6407 [deg]
RA_OF_ASC_NODE = 229.0798 [deg]
ARG_OF_PERICENTER = 124.8351 [deg]
MEAN_ANOMALY = 329.3296 [deg]
NORAD_CAT_ID = 25544`;
// The epochs a hand-written OMM may give, which a JavaScript Date reads or refuses.
const CUSTOM_EPOCHS = [
  "2018-12-08T16:38:40",
  "2018-12-08T16:38:40.6",
  "2018-12-08T16:38:40.1234567890123",
  "2018-12-08T16:38:40.623072Z",
  "2018-12-08T16:38",
  "2018-12-08 16:38:40.623072",
  "2018-12-08 16:38",
  "2018-12-08\t16:38:40",
  "2018-12-08t16:38:40",
  "2018-12-08",
  "2018-12",
  "2018",
  "2018-12-08T24:00:00",
  "2018-04-31T00:00:00",
  "1999-12-31T23:59:59.9999999",
  "2018-12-8T16:38:40",
  "2018-342T16:38:40",
  "2018-12-08T16",
  "2018-12-08T1:02:03",
  "2018-12-08T24:00:01",
  "2018-12-08T23:60:00",
  "2018-12-08T16:38:60",
  "2018-12-00T00:00:00",
  "2018-13-01T00:00:00",
  "2018-12-32T00:00:00",
  "2018-12-08T16:38:40.",
  "2018-12-08T16:38:40,5",
  "2018-12-08T16:38:40+01:00",
  "2018-12-08T16:38:40.623072z",
  "20181208T163840",
];

// No dependency scan: nothing here is served to a browser, and on a cold cache the
// scan reports errors for entry points this script never loads.
const server = await createServer({
  root: repoRoot,
  configFile: false,
  appType: "custom",
  // configFile is off, so the @/ path alias from tsconfig.json has to be enabled here.
  resolve: { tsconfigPaths: true },
  logLevel: "error",
  optimizeDeps: { noDiscovery: true },
  server: { middlewareMode: true, hmr: false },
});
try {
  const runner = createServerModuleRunner(server.environments.ssr, { hmr: false });
  // The web formats for the browser's region (docs/adr/0015-formats-follow-the-device.md);
  // the native tests format en-US to compare.
  const { formatWeekdayDate, setFormatLocale } = await runner.import("/src/modules/util/formats.ts");
  setFormatLocale("en-US");
  const gp = await runner.import("/src/modules/util/gp.ts");
  const { greenwichHourAngle } = await runner.import("/src/modules/util/temeToFixed.ts");
  const { sampleInterval, gridAnchorEpochMs } = await runner.import("/src/modules/util/sgp4Worker.ts");
  const { default: Orbit } = await runner.import("/src/modules/Orbit.ts");
  const entityInfo = await runner.import("/src/modules/util/entityInfo.ts");
  const { VIEWER_PARAMS } = await runner.import("/src/modules/util/bookmarks.ts");
  const satcatCodes = await runner.import("/src/config/satcatCodes.ts");
  const gcatCodes = await runner.import("/src/config/gcatCodes.ts");
  const { externalLinks } = await runner.import("/src/config/externalLinks.ts");
  const instrumentImagery = await runner.import("/src/config/instrumentImagery.ts");
  const { IMAGERY_PROVIDERS } = instrumentImagery;
  const { WAVEBAND_COLUMNS, wavebandCells } = await runner.import("/src/config/wavebands.ts");

  const input = fs.readFileSync(inputPath, "utf8");
  const records = gp.parseGpPayload(input);

  const parsed = records.map((record) => ({
    name: gp.recordName(record),
    satnum: gp.recordSatnum(record),
    orbitClass: gp.orbitClassOf(record),
    approximatePeriodMinutes: gp.approximatePeriodMinutes(record),
  }));

  const propagation = records.flatMap((record, index) => {
    const satrec = gp.createSatrec(record);
    // Whole minutes, so an instant is exact in every language that reads it back.
    const epochMs = Math.round((satrec.jdsatepoch - 2440587.5) * 1440) * MS_PER_MINUTE;
    return OFFSETS_MINUTES.map((offset) => {
      const instantMs = epochMs + offset * MS_PER_MINUTE;
      const state = satellitejs.propagate(satrec, new Date(instantMs));
      if (!state?.position || !state.velocity) {
        throw new Error(`${parsed[index].name}: no state at ${new Date(instantMs).toISOString()}`);
      }
      const { x, y, z } = state.position;
      // The same rotation the propagation worker applies (sgp4Worker), in metres.
      const angle = greenwichHourAngle(instantMs);
      const [c, s] = [Math.cos(angle), Math.sin(angle)];
      // The Orbit tab's live position.
      const { latitude, longitude, height, velocity } = new Orbit(parsed[index].name, record).positionGeodetic(new Date(instantMs), true);
      return {
        record: index,
        instant: new Date(instantMs).toISOString(),
        geodetic: { latitude, longitude, height, velocity },
        temePositionKm: [x, y, z],
        temeVelocityKmPerSecond: [state.velocity.x, state.velocity.y, state.velocity.z],
        fixedPositionMetres: [(c * x + s * y) * 1000, (-s * x + c * y) * 1000, z * 1000],
      };
    });
  });

  // The grid the web app samples a window on, an hour past each epoch: half an
  // orbit back and one and a half forward, as trajectoryWindow.ts asks for it.
  const grids = records.map((record, index) => {
    const satrec = gp.createSatrec(record);
    const periodMs = ((2 * Math.PI) / satrec.no) * MS_PER_MINUTE;
    const now = gridAnchorEpochMs(satrec) + 60 * MS_PER_MINUTE;
    const chunk = sampleInterval(satrec, now - 0.5 * periodMs, now + 1.5 * periodMs);
    const every = 20;
    return {
      record: index,
      anchorEpochMs: chunk.anchorEpochMs,
      stepSeconds: chunk.stepSeconds,
      samples: Array.from({ length: Math.ceil(chunk.positionsFixed.length / 3 / every) }, (_, k) => ({
        index: chunk.firstIndex + k * every,
        fixedPositionMetres: Array.from(chunk.positionsFixed.subarray(k * every * 3, k * every * 3 + 3)),
      })),
    };
  });

  // The axes Cesium's EntityView holds a tracked satellite's viewFrom in, at each state above:
  // its own code, handed the propagated positions, which it reads again a millisecond on. Its
  // camera is a stand-in that keeps the transform it is given.
  const { JulianDate: TrackingDate } = await runner.import("@cesium/core");
  const { CallbackPositionProperty, Entity, EntityView, SceneMode } = await runner.import("@cesium/engine");
  const trackingFrames = records.flatMap((record, index) => {
    const satrec = gp.createSatrec(record);
    const fixedAt = (ms) => {
      const { x, y, z } = satellitejs.propagate(satrec, new Date(ms)).position;
      const angle = greenwichHourAngle(ms);
      const [c, s] = [Math.cos(angle), Math.sin(angle)];
      return [(c * x + s * y) * 1000, (-s * x + c * y) * 1000, z * 1000];
    };
    return propagation
      .filter((state) => state.record === index)
      .map(({ instant }) => {
        const instantMs = Date.parse(instant);
        const time = TrackingDate.fromDate(new Date(instantMs));
        // Cesium asks for the instant and a millisecond on, which whole milliseconds hold exactly.
        const position = new CallbackPositionProperty((at, result) => {
          const [x, y, z] = fixedAt(instantMs + Math.round(TrackingDate.secondsDifference(at, time) * 1000));
          return Object.assign(result ?? {}, { x, y, z });
        }, false);
        const camera = {
          position: { x: 0, y: 0, z: 1 },
          direction: { x: 0, y: 0, z: -1 },
          up: { x: 0, y: 1, z: 0 },
          right: { x: 1, y: 0, z: 0 },
          _setTransform(transform) {
            this.transform = Array.from(transform);
          },
          lookAtTransform() {},
        };
        const view = new EntityView(new Entity({ position, viewFrom: { x: 1, y: 1, z: 1 } }), { mode: SceneMode.SCENE3D, camera });
        view.update(time);
        const m = camera.transform;
        return {
          record: index,
          instant,
          positionMetres: fixedAt(instantMs),
          millisecondOnMetres: fixedAt(instantMs + 1),
          axes: { x: m.slice(0, 3), y: m.slice(4, 7), z: m.slice(8, 11) },
        };
      });
  });

  // The info panel's Orbit, Spacecraft and Instruments tabs: derived, curated, GCAT, SATCAT
  // and CEOS facts, then the element set as the panel shows it.
  const details = records.map((record, index) => {
    const orbit = new Orbit(parsed[index].name, record);
    const { orbitClass, chips, status, orbitRows, spacecraftRows, instruments } = entityInfo.getSatelliteInfo(orbit, gp.orbitClassOf(record), record.metadata ?? {});
    return { facts: { orbitClass, chips, status, orbitRows, spacecraftRows, instruments }, elements: entityInfo.getElementsInfo(orbit) };
  });

  // The Imagery tab's pictures: both providers, a stopped layer, the clamp off the pole,
  // toFixed's ties either side of zero and its "-0.00", the day before a midnight, and
  // a layer the query has to encode.
  const daily = { provider: "gibs", layer: "MODIS_Terra_CorrectedReflectance_TrueColor", format: "jpeg", daily: true };
  const imageryPreviews = [
    [daily, { latitude: 10, longitude: 20 }, 32, "2026-11-12T03:00:00Z"],
    [{ ...daily, end: "2022-10-10" }, { latitude: 0, longitude: 0 }, 32, "2026-11-12T03:00:00Z"],
    [{ provider: "gibs", layer: "GOES-East_ABI_GeoColor", format: "png", daily: false }, { latitude: 0.02, longitude: -75.2 }, 72, "2026-11-12T03:00:00Z"],
    [daily, { latitude: -85, longitude: 179.5 }, 32, "2026-11-12T03:00:00Z"],
    [daily, { latitude: 63.4, longitude: -3 }, 32, "2026-11-12T03:00:00Z"],
    [daily, { latitude: 18.125, longitude: 32.125 }, 32, "2026-11-12T03:00:00Z"],
    [daily, { latitude: -18.125, longitude: -32.125 }, 32, "2026-11-12T03:00:00Z"],
    [daily, { latitude: 0, longitude: -32.001 }, 32, "2026-01-01T00:00:00.500Z"],
    [{ provider: "eumetview", layer: "mtg_fd:rgb_geocolour", format: "png", daily: false }, { latitude: 0, longitude: 0 }, 72, "2026-11-12T03:00:00Z"],
    [{ provider: "eumetview", layer: "eps:m03_rgb_natural_fog", format: "png", daily: false, end: "2026-01-01" }, { latitude: 40, longitude: 10 }, 32, "2026-11-12T03:00:00Z"],
    [{ provider: "gibs", layer: "a b/c&d+é", format: "png", daily: true }, { latitude: 0, longitude: 0 }, 32, "2026-11-12T03:00:00Z"],
  ].map(([preview, centre, halfWidthDeg, now]) => ({
    preview,
    centre,
    halfWidthDeg,
    nowMs: Date.parse(now),
    url: instrumentImagery.imageryPreviewUrl(preview, instrumentImagery.previewBounds(centre, halfWidthDeg), new Date(now)),
  }));

  // The Instruments tab's band strips, each once: the records' instruments', then
  // wavebands.test.ts's radar bands sharing a column, and a class it does not know.
  const wavebandStrips = [
    ...new Set(
      [...details.flatMap((detail) => detail.facts.instruments.map((instrument) => instrument.bands)), ["MW", "Ku-Band", "C-Band"], ["THz", "VIS"]].map((bands) =>
        JSON.stringify(bands),
      ),
    ),
  ].map((key) => ({ bands: JSON.parse(key), cells: wavebandCells(JSON.parse(key)) }));

  // Passes over each station from the minute after the epoch, in both modes: the
  // record's own swath (or the default), and an asymmetric one for the satellites
  // that carry a swath at all.
  const { DEFAULT_SWATH_KM, swathExtentsOf } = await runner.import("/src/config/satelliteMetadata.ts");
  const passes = records.flatMap((record, index) => {
    const orbit = new Orbit("", record);
    const startMs = Math.ceil((orbit.julianDate - 2440587.5) * 1440) * MS_PER_MINUTE;
    const start = new Date(startMs);
    const end = new Date(startMs + PASS_WINDOW_DAYS * 1440 * MS_PER_MINUTE);
    const own = swathExtentsOf(record.metadata ?? {});
    const swaths = own ? [own, ASYMMETRIC_SWATH] : [{ starboardKm: DEFAULT_SWATH_KM / 2, portKm: DEFAULT_SWATH_KM / 2 }];
    return STATIONS.flatMap((station, stationIndex) => {
      const position = { latitude: station.latitude, longitude: station.longitude, height: 0 };
      const strip = ({ name: _name, ...pass }) => pass;
      return [
        { record: index, station: stationIndex, startMs, endMs: end.getTime(), mode: "elevation", passes: orbit.computePassesElevation(position, start, end).map(strip) },
        ...swaths.map((swath) => ({
          record: index,
          station: stationIndex,
          startMs,
          endMs: end.getTime(),
          mode: "swath",
          swath,
          passes: orbit.computePassesSwath(position, swath, start, end).map(strip),
        })),
      ];
    });
  });

  // The edge cases, over stations of their own after the named ones.
  const edgeStations = [];
  const passEdges = EDGE_RECORDS.flatMap((index) => {
    const record = records[index];
    const orbit = new Orbit("", record);
    const strip = ({ name: _name, ...pass }) => pass;
    const [first] = passes.find((entry) => entry.record === index && entry.station === 0 && entry.mode === "elevation").passes;
    const munich = { latitude: STATIONS[0].latitude, longitude: STATIONS[0].longitude, height: 0 };
    // Whole milliseconds, so a window's edge is exact in every language.
    const [start, end] = [Math.round(first.start), Math.round(first.end)];
    const middle = Math.round((start + end) / 2);
    const windows = [
      [middle, middle + 180 * MS_PER_MINUTE],
      [start - 30 * MS_PER_MINUTE, middle],
      [start + 20_000, end - 20_000],
    ];
    const elevation = windows.map(([startMs, endMs]) => ({
      record: index,
      station: 0,
      startMs,
      endMs,
      mode: "elevation",
      passes: orbit.computePassesElevation(munich, new Date(startMs), new Date(endMs)).map(strip),
    }));
    // Closest approach 25 s off the minute grid, at that pass's apex.
    const closest = Math.round(first.apex / MS_PER_MINUTE) * MS_PER_MINUTE + 25_000;
    const here = orbit.positionGeodetic(new Date(closest));
    const ahead = orbit.positionGeodetic(new Date(closest + 10_000));
    const rad = Math.PI / 180;
    const [lat1, lon1, lat2, lon2] = [here.latitude * rad, here.longitude * rad, ahead.latitude * rad, ahead.longitude * rad];
    const bearing = Math.atan2(Math.sin(lon2 - lon1) * Math.cos(lat2), Math.cos(lat1) * Math.sin(lat2) - Math.sin(lat1) * Math.cos(lat2) * Math.cos(lon2 - lon1));
    const narrow = NARROW_SWATHS.map(({ offsetKm, swath }) => {
      const delta = offsetKm / MEAN_EARTH_RADIUS_KM;
      const starboard = bearing + Math.PI / 2;
      const lat = Math.asin(Math.sin(lat1) * Math.cos(delta) + Math.cos(lat1) * Math.sin(delta) * Math.cos(starboard));
      const lon = lon1 + Math.atan2(Math.sin(starboard) * Math.sin(delta) * Math.cos(lat1), Math.cos(delta) - Math.sin(lat1) * Math.sin(lat));
      const station = { name: "", latitude: lat / rad, longitude: lon / rad };
      edgeStations.push(station);
      const [startMs, endMs] = [closest - 10 * MS_PER_MINUTE, closest + 10 * MS_PER_MINUTE];
      return {
        record: index,
        station: STATIONS.length + edgeStations.length - 1,
        startMs,
        endMs,
        mode: "swath",
        swath,
        passes: orbit.computePassesSwath({ ...station, height: 0 }, swath, new Date(startMs), new Date(endMs)).map(strip),
      };
    });
    return elevation.concat(narrow);
  });

  // How the info panel presents a pass list: the table's rows, the headline's
  // summary, the countdown, and the timeline strip, an hour into the window.
  const { JulianDate } = await runner.import("@cesium/core");
  const passPredictor = await runner.import("/src/modules/PassPredictor.ts");
  const { passTimelineLayout } = await runner.import("/src/modules/util/passTimeline.ts");
  const { compassPoint } = await runner.import("/src/modules/skyGeometry.ts");
  const presentation = passes
    .filter((entry) => entry.passes.length > 0)
    .map((entry) => {
      const nowMs = entry.startMs + 60 * MS_PER_MINUTE;
      const named = entry.passes.map((pass) => ({ ...pass, name: parsed[entry.record].name, groundStationName: STATIONS[entry.station].name || "station" }));
      const now = JulianDate.fromDate(new Date(nowMs));
      return {
        nowMs,
        rows: passPredictor.toPassRows(named, now, "groundStationName", entry.mode).map(({ countdown, startLabel, endLabel, primary, secondary }) => ({
          countdown,
          startLabel,
          endLabel,
          primary,
          secondary,
        })),
        summaries: named.map((pass) => passPredictor.passSummary(pass)),
        visible: passPredictor.filterPasses(named, now, false).length,
        layout: passTimelineLayout(named, nowMs),
      };
    });
  const countdowns = [-1, 0, 999, 1000, 59_999, 60_000, 3_599_999, 3_600_000, 86_399_999, 86_400_000, 200_000_000].map((untilMs) => ({
    untilMs,
    text: passPredictor.formatCountdown(0, { start: untilMs, end: untilMs + 600_000 }),
  }));
  const compassPoints = [-11.25, 0, 11.24, 11.25, 33.75, 180, 348.75, 359.99, 371.25].map((azimuth) => ({ azimuth, point: compassPoint(azimuth) }));

  // Links (ADR 0001): each field kind's answer for awkward input, then whole links
  // decoded onto a preset's defaults and written back, over the parameters and
  // vocabularies the native app honours. The query string goes through
  // vue-router's own parser and serializer, as the web app's does.
  const codec = await runner.import("/src/modules/util/urlCodec.ts");
  const { parseQuery, stringifyQuery } = await runner.import("vue-router");
  const { PIXEL_RATIO_RANGE, FRAME_RATES, FPS_PANELS, BENCHMARK_MODES, offeredPixelRatio, pixelRatioValue, pixelRatiosFor } = await runner.import("/src/config/rendering.ts");
  const { imageryProviderNames, baseLayerNames } = await runner.import("/src/modules/CesiumLayerProviders.ts");
  const { UNSEEN_MODES } = await runner.import("/src/modules/util/visibility.ts");
  const { CAMERA_MODES } = await runner.import("/src/config/viewModes.ts");
  const { STAR_MAPS } = await runner.import("/src/config/starMaps.ts");
  const vocabulary = {
    components: ["Point", "Label", "Orbit", "Orbit track", "Ground track", "Ground track fan", "Sensor cone", "3D model", "Ground station link"],
    // The registry whole: the app draws three of the base maps, and a link keeps the rest.
    layers: imageryProviderNames(),
    baseLayers: baseLayerNames(),
    terrain: ["None", "ReEarth"],
    // Whole, Tycho1K included: the app draws it as DeepStar1K, and a link keeps it.
    stars: [...STAR_MAPS],
    overpass: ["elevation", "swath"],
    scenes: ["3D", "2D", "Sky"],
    unseen: [...UNSEEN_MODES],
    cameras: [...CAMERA_MODES],
    pixelRatioRange: [...PIXEL_RATIO_RANGE],
    frameRates: [...FRAME_RATES],
    fpsPanels: [...FPS_PANELS],
    benchmarkModes: [...BENCHMARK_MODES],
  };
  // What a `pixelratio` draws at on a screen, and the Graphics panel's rungs there.
  const sampleRatios = ["1", "1.3", "1.5", "1.75", "2", "2.25", "3", "4", "native"];
  const pixelRatioLadders = [1, 1.25, 1.5, 2, 2.625, 2.75, 3, 3.5].map((screen) => ({
    screen,
    rungs: [...pixelRatiosFor(screen)],
    values: Object.fromEntries(sampleRatios.map((ratio) => [ratio, pixelRatioValue(ratio, screen)])),
    offered: Object.fromEntries(sampleRatios.map((ratio) => [ratio, offeredPixelRatio(ratio, screen) ?? null])),
  }));
  const kinds = {
    plainString: codec.plainString(),
    replayLabel: codec.replayLabel(),
    stringList: codec.stringList(),
    tildeEscapedStringList: codec.tildeEscapedStringList(),
    components: codec.closedStringList(() => vocabulary.components),
    layers: codec.layerList(() => vocabulary.layers),
    groundStationList: codec.groundStationList(),
    timestamp: codec.timestamp(),
    overpass: codec.enumString(vocabulary.overpass),
    // The native app keeps these among the foreign parameters, read with the web's kinds.
    fpsPanel: codec.enumString(vocabulary.fpsPanels),
    benchmarkMode: codec.enumString(vocabulary.benchmarkModes),
    pixelRatio: codec.ratioOrNative(...vocabulary.pixelRatioRange),
    frameRate: codec.enumString(vocabulary.frameRates),
  };
  const PARSE_CASES = {
    pixelRatio: ["native", "1", "1.3", "4", "2.0", "01.50", "0.5", "4.01", "", " 2", "+2", "1e0", ".5", "2.", "Infinity", "Native", "١"],
    plainString: ["", "ISS (ZARYA)", "a,b~c"],
    replayLabel: ["Munich", "Munich_2", "Station −1", "−33,92°, −70,60°", "48.14°, -11.58°", "−33,92°, −70,60°_2"],
    stringList: ["", ",", "Weather", "GNSS,,Weather,", "Space Station,OT"],
    tildeEscapedStringList: ["", "NOAA~19", "ISS (ZARYA),NOAA 19", "A~B~C,,D"],
    components: ["", "Point", "Point,Label,Orbit", "Sensor-cone,Ground-track", "Bogus", "Point,Bogus", "Bogus,Nonsense", "3D model,Label", "Orbit track"],
    layers: [
      "",
      "VersaTiles",
      "NaturalEarth,VersaTiles",
      "VersaTiles_0.5",
      "VersaTiles_.50",
      "VersaTiles_1",
      "VersaTiles_1.0",
      "VersaTiles_0",
      "VersaTiles_2",
      "VersaTiles_",
      "_0.5",
      "VersaTiles_abc",
      "VersaTiles_0x1",
      "VersaTiles_1e-1",
      "VersaTiles_0.0000001",
      "VersaTiles_0.000001",
      "OSM",
      "OSM,BlackMarble",
      "Offline",
      "Tiles,NaturalEarth_0.3",
    ],
    groundStationList: [
      "",
      "48.1351,11.582",
      "46.5935,7.9091",
      "0,11.5",
      "-33.9249,18.4241,Cape Town",
      "48.1,11.5,Munich_47,8",
      "48.1,11.5,",
      "48.1",
      "1,2,3,4",
      "abc,11.5",
      "48.1abc,11.5",
      " 48.1,11.5",
      "1e1,-2.5e-1",
      "Infinity,1",
      "__48,11__",
    ],
    timestamp: [
      "2026-10-04T20:46Z",
      "2026-10-04T20:46:59Z",
      "2026-10-04T20:46:30.999Z",
      "2026-10-04T20:46",
      "2026-10-04",
      "2019-07-15T15:52",
      "2026-10-04T22:46+02:00",
      "Point",
      "",
    ],
    overpass: ["elevation", "swath", "Swath", ""],
    fpsPanel: ["true", "graph", "false", "Graph", ""],
    benchmarkMode: ["true", "run", "send", "false", "RUN", ""],
    frameRate: ["30", "60", "max", "120", "Max", ""],
  };
  const FORMAT_CASES = {
    pixelRatio: ["native", "2", "2.0", "1.75", "9", "bogus"],
    plainString: ["", "ISS (ZARYA)"],
    replayLabel: ["Station −1", "−33,92°, −70,60°", "48,14°, -11,58°", "48,14°, -11,58°_2"],
    stringList: [[], ["Weather"], ["GNSS", "Space Station"], ["a,b"]],
    tildeEscapedStringList: [[], ["NOAA 19"], ["A~B"], ["a,b"]],
    components: [[], ["Point", "Label"], ["Sensor cone"], ["Bogus"]],
    layers: [["NaturalEarth"], ["VersaTiles_0.5"], ["OSM"], ["VersaTiles_2"]],
    groundStationList: [
      [],
      [{ lat: 48.1351, lon: 11.582 }],
      [{ lat: 46.59354, lon: 7.90905, name: "Jungfraujoch" }],
      [{ lat: 0, lon: -0.00005 }],
      [{ lat: 1.00005, lon: 2.00015 }],
      [{ lat: 1, lon: 2, name: "a,b" }],
      [{ lat: 1, lon: 2, name: "a_b" }],
      [
        { lat: 1, lon: 2, name: "" },
        { lat: 3, lon: 4, name: "Two" },
      ],
    ],
    timestamp: [null, "2026-10-04T20:46:59.999Z", "2026-10-04T20:46Z"],
    overpass: ["elevation", "swath", "bogus"],
    fpsPanel: ["graph", "true"],
    benchmarkMode: ["run", "send", "true"],
    frameRate: ["max", "30", "120"],
  };
  // `value` is absent where the kind refuses the input.
  const answer = (entry, attempt) => (attempt.ok ? Object.assign(entry, { value: attempt.value }) : entry);
  const fieldKinds = Object.entries(kinds).map(([kind, field]) => ({
    kind,
    parses: PARSE_CASES[kind].map((raw) => answer({ raw }, field.parse(raw))),
    formats: FORMAT_CASES[kind].map((value) => answer({ input: value }, field.format(value))),
  }));

  const schema = [
    { name: "elements", kind: kinds.components },
    { name: "sats", kind: kinds.tildeEscapedStringList },
    { name: "xsats", kind: kinds.tildeEscapedStringList },
    { name: "tags", kind: kinds.stringList },
    { name: "gs", kind: kinds.groundStationList },
    { name: "track", kind: kinds.plainString },
    { name: "overpass", kind: kinds.overpass },
    { name: "layers", kind: kinds.layers },
    { name: "imagery", kind: kinds.stringList },
    { name: "replay", kind: kinds.replayLabel },
    { name: "replaylayer", kind: kinds.plainString },
    { name: "terrain", kind: codec.enumString(vocabulary.terrain) },
    { name: "stars", kind: codec.enumString(vocabulary.stars) },
    { name: "scene", kind: codec.enumString(vocabulary.scenes) },
    { name: "unseen", kind: codec.enumString(vocabulary.unseen) },
    { name: "camera", kind: codec.enumString(vocabulary.cameras) },
    { name: "pixelratio", kind: kinds.pixelRatio },
    { name: "framerate", kind: kinds.frameRate },
    { name: "time", kind: kinds.timestamp },
  ];
  const owned = new Set(schema.map((spec) => spec.name));
  const globalDefaults = {
    elements: ["Point", "Label"],
    sats: [],
    xsats: [],
    tags: [],
    gs: [],
    track: "",
    overpass: "elevation",
    layers: ["NaturalEarth"],
    imagery: [],
    replay: "",
    replaylayer: "",
    terrain: "None",
    stars: "Tycho1K",
    scene: "3D",
    unseen: "dim",
    camera: "Fixed",
    pixelratio: "native",
    framerate: "60",
    time: null,
  };
  const PRESETS = {
    default: { tags: "Weather" },
    demo: { tags: "GNSS", elements: "Point,Orbit,Ground track", overpass: "swath", layers: "VersaTiles" },
  };
  const LINK_CASES = [
    ["default", ""],
    ["default", "tags=Weather"],
    ["default", "imagery=cmr:B,cmr:A&replay=Munich&replaylayer=cmr:B"],
    ["default", "gs=-33.9200,-70.6000&replay=%E2%88%9233,92%C2%B0,+%E2%88%9270,60%C2%B0"],
    ["default", "tags="],
    ["default", "tags=&sats=ISS+(ZARYA)&track=ISS+(ZARYA)&elements=Point,Label,Orbit,3D+model&layers=VersaTiles"],
    ["default", "scene=Sky&gs=46.5935,7.9091&terrain=ReEarth&layers=VersaTiles&stars=DeepStar2K&time=2026-10-04T19:22Z&tags=GNSS,Weather,OneWeb&elements=Point,Label"],
    ["default", "sats=NOAA~19,METOP-B&elements=Point,Sensor-cone&xsats=A%2CB"],
    ["default", "layers=Bogus&terrain=CesiumWorldTerrain&overpass=Swath&time=Point&gs=abc,1_2,3"],
    ["default", "embed&tags=Weather&tags=GNSS&bench=true&utm_source=x+y"],
    ["default", "track=&gs=&elements="],
    ["default", "scene=Columbus&gs=46.5935,7.9091"],
    ["default", "scene=2D&tags=Science"],
    ["demo", "scene=2D&track=ISS+(ZARYA)"],
    ["default", "scene=Sky&track=ISS+(ZARYA)"],
    ["default", "scene=Sky&unseen=hide&gs=48.1372,11.5756,Munich"],
    ["default", "unseen=show"],
    ["default", "camera=Inertial&scene=Sky&gs=48.1372,11.5756"],
    ["default", "camera=inertial"],
    ["demo", "camera=Fixed"],
    ["default", "unseen=dim&unseen=Hide"],
    ["default", "stars=Tycho1K&tags=GNSS"],
    ["default", "stars=DeepStar1K"],
    ["default", "stars=deepstar2k&layers=VersaTiles"],
    ["default", "layers=NaturalEarth,VersaTiles_0.50,BlackMarble"],
    ["default", "pixelratio=1.5&tags=Starlink"],
    ["default", "pixelratio=native"],
    ["default", "pixelratio=2&msaa=4"],
    ["default", "framerate=max&pixelratio=1"],
    ["default", "framerate=30&fps=true"],
    ["default", "framerate=120"],
    ["default", "layers=OSM_0.5,Tiles,Nextrad_0.3"],
    ["default", "layers=Tiles,VersaTiles_0.5,Offline"],
    ["default", "sats=Caf%C3%A9+1,%E2%9C%93&track=a%26b%3Dc%23d"],
    ["demo", ""],
    ["demo", "tags=GNSS"],
    ["demo", "tags=Weather&overpass=elevation&layers=NaturalEarth"],
    ["demo", "elements=Point,Label"],
    [
      "default",
      "sats=NOAA+20+(JPSS-1)&imagery=gibs:VIIRS_NOAA20_CorrectedReflectance_TrueColor_Granule&replay=Munich&time=2026-11-20T09:49Z&elements=Point,Label,Ground+track+fan",
    ],
  ];
  // Analytics gets whole-degree station coordinates and redacted replay labels.
  const { sanitizePostHogUrl } = await runner.import("/src/modules/util/posthogPrivacy.ts");
  const sanitized = [
    "https://satvis.space/",
    "https://satvis.space/?gs=48.1351,11.5820",
    "https://satvis.space/?gs=48.1351,11.5820&replay=48.14%C2%B0,+11.58%C2%B0",
    "https://satvis.space/?replay=48,14%C2%B0,+11,58%C2%B0&replay=Munich#map",
    "https://satvis.space/ot?tags=OT&gs=-33.9249,-0.5,Cape+Town_46.5935,7.9091&time=2026-10-04T08:52Z",
    "https://satvis.space/?sats=NOAA+19&gs=.5,1e1#gs=1.5,2.5",
    "https://satvis.space/?xgs=48.1351,11.5820",
  ].map((url) => ({ url, sanitized: sanitizePostHogUrl(url) }));
  const links = LINK_CASES.map(([preset, query]) => {
    const defaults = codec.decode(PRESETS[preset], schema, globalDefaults).patch;
    const parsedQuery = parseQuery(query);
    const ownedQuery = {};
    const foreign = {};
    for (const [key, value] of Object.entries(parsedQuery)) {
      if (!owned.has(key)) {
        foreign[key] = value;
        continue;
      }
      const first = Array.isArray(value) ? value[0] : value;
      if (typeof first === "string") {
        ownedQuery[key] = first;
      }
    }
    const { patch, invalid } = codec.decode(ownedQuery, schema, defaults);
    return { preset, query, state: patch, invalid, written: stringifyQuery({ ...foreign, ...codec.encode(patch, defaults, schema) }) };
  });
  // What the store keeps of a link's layers (`setLayers`), and what choosing a base
  // map in the Map panel leaves of them (`setBaseLayer`).
  const { createPinia, setActivePinia } = await runner.import("pinia");
  const { useCesiumStore } = await runner.import("/src/stores/cesium.ts");
  setActivePinia(createPinia());
  const cesiumStore = useCesiumStore();
  const LAYER_STACKS = [
    [],
    ["NaturalEarth"],
    ["OSM"],
    ["Tiles"],
    ["NaturalEarth", "VersaTiles_0.5", "BlackMarble"],
    ["BlackMarble", "OSM"],
    ["OSM_0.5", "Tiles", "Nextrad_0.3"],
    ["Tiles", "VersaTiles_0.5", "Nextrad"],
    ["Bogus", "VersaTiles_2", "BlackMarble_0.25", "Tiles_x"],
  ];
  const layerStacks = LAYER_STACKS.map((named) => {
    cesiumStore.setLayers(named);
    const layers = [...cesiumStore.layers];
    const withBase = Object.fromEntries(
      ["NaturalEarth", "BlackMarble"].map((base) => {
        cesiumStore.setLayers(named);
        cesiumStore.setBaseLayer(base);
        return [base, [...cesiumStore.layers]];
      }),
    );
    return { named, layers, withBase };
  });

  const hourAngles = HOUR_ANGLE_INSTANTS.map((instant) => ({ instant, radians: greenwichHourAngle(Date.parse(instant)) }));

  // The sky view's verdict on what could be seen (ADR 0010): the sun, Earth's
  // shadow, and the verdict at the edges of its cut-offs.
  const sky = await runner.import("/src/modules/util/visibility.ts");
  const sunDirections = HOUR_ANGLE_INSTANTS.map((instant) => ({ instant, direction: sky.sunDirection(Date.parse(instant), { x: 0, y: 0, z: 0 }) }));
  const shadowSun = sky.sunDirection(Date.parse("2026-10-05T17:45:00Z"), { x: 0, y: 0, z: 0 });
  const shadows = [
    [-7e6, 0, 0],
    [7e6, 0, 0],
    [0, 7e6, 0],
    [-7e6, 6.3e6, 0],
    [-7e6, 6.4e6, 0],
    [-42e6, 0, 1e6],
    [-7e6, 0, 6.5e6],
  ].map(([x, y, z]) => {
    const position = { x, y, z };
    return { position, sun: shadowSun, inShadow: sky.inEarthShadow(position, shadowSun) };
  });
  const verdicts = [
    [sky.DARK_SKY_SUN_ELEVATION, true, 1000],
    [sky.DARK_SKY_SUN_ELEVATION + 0.001, true, 1000],
    [-20, true, sky.MAX_VISIBLE_RANGE_KM],
    [-20, true, sky.MAX_VISIBLE_RANGE_KM + 0.001],
    [-20, false, 1000],
    [-20, false, 36_000],
    [10, false, 1000],
    [10, true, 36_000],
  ].map(([sunElevation, sunlit, rangeKm]) => ({ sunElevation, sunlit, rangeKm, visibility: sky.visibility(sunElevation, sunlit, rangeKm) }));

  // Case, accents and digits, against Swift's `localizedCompare`.
  const GROUP_NAMES = ["Weather", "active", "GNSS", "Guowang", "Éclair", "eutelsat", "IridiumNEXT", "iridium", "OneWeb", "Starlink 2", "Starlink 10"];

  // The sky view's lock card: where to look, rounded and grouped, and the verdict's words.
  const skyCard = await runner.import("/src/modules/skyCard.ts");
  const lockPositions = [
    [0, 0.4, 412.5],
    [-0.4, 12, 999.5],
    [11.25, 30.5, 1540.2],
    [192.3, 47.06, 4999.5],
    [359.6, 89.6, 38_362.4],
    [10, -0.3, 500],
  ].map(([azimuth, elevation, rangeKm]) => {
    const { text, spoken } = skyCard.lockPosition(azimuth, elevation, rangeKm);
    return { azimuth, elevation, rangeKm, text, spoken };
  });

  // The clock deck's day, in regions whose locale data the browser and Apple's write
  // differently ("Sept", "25. Oct"): the one format held to the web in more than en-US.
  const weekdayDates = [
    ["en-US", "2026-10-25T23:30:00Z"],
    ["en-DE", "2026-10-25T23:30:00Z"],
    ["en-GB", "2026-09-06T00:00:00Z"],
    ["en-AU", "2026-06-07T12:00:00Z"],
    ["en-AU", "2026-07-01T23:59:59Z"],
    ["en-CA", "2026-01-05T00:00:00Z"],
    ["en-AT", "2026-12-31T00:00:00Z"],
    ["en-CH", "2026-02-01T00:00:00Z"],
    ["en-IN", "2026-03-15T00:00:00Z"],
  ].map(([locale, at]) => {
    setFormatLocale(locale);
    return { locale, at, text: formatWeekdayDate(Date.parse(at)) };
  });
  setFormatLocale("en-US");

  // Bookmarks (ADR 0011): what a card says of a scene, and the name a scene is given,
  // against the default preset's defaults and the demo preset's, for the default
  // preset's featured bookmarks among others.
  const bookmarks = await runner.import("/src/modules/util/bookmarks.ts");
  const formats = await runner.import("/src/modules/util/formats.ts");
  const { timeAgo } = formats;
  const corePresets = parseYaml(fs.readFileSync(path.join(repoRoot, "worker/src/config/satvis.core.yaml"), "utf8")).presets;
  const featured = corePresets.find(({ name }) => name === "default").featured ?? [];
  const BOOKMARK_NOW = "2026-10-08T12:00:00Z";
  const BOOKMARK_CASES = [
    ["default", {}],
    ["default", { tags: "", sats: "ISS (ZARYA)", track: "ISS (ZARYA)", time: "2026-10-04T02:07Z" }],
    ["default", { scene: "Sky", gs: "46.5935,7.9091,Lauterbrunnen_48.1,11.5", tags: "GNSS,Weather,OneWeb" }],
    ["default", { scene: "Sky", gs: "46.5935,7.9091" }],
    ["default", { scene: "Sky", gs: "-33.92495,18.42405" }],
    ["default", { scene: "Sky" }],
    ["default", { scene: "Sky", gs: "" }],
    ["default", { sats: "A,B,C" }],
    ["default", { tags: "", sats: "A,B" }],
    ["default", { tags: "", sats: "A" }],
    ["default", { tags: "" }],
    ["default", { scene: "2D", tags: "Science" }],
    ["default", { scene: "Columbus" }],
    ["default", { scene: "Bogus" }],
    ["default", { track: "NOAA 19" }],
    ["default", { tags: "Stations", track: "ISS (ZARYA)" }],
    ["default", { tags: "GNSS" }],
    ["default", { tags: "OT", sats: "X" }],
    ["default", { time: "2025-12-31T23:59Z" }],
    ["default", { time: "not a time" }],
    ...Array.from({ length: 12 }, (_, month) => ["default", { time: `2026-${String(month + 1).padStart(2, "0")}-09T07:05Z` }]),
    ["demo", {}],
    ["demo", { scene: "Sky", gs: "1,2,Home" }],
    ...featured.map(({ query = {} }) => ["default", query]),
  ];
  const summaries = BOOKMARK_CASES.map(([preset, query]) => {
    const summary = bookmarks.summarize(query, PRESETS[preset]);
    return { preset, query, summary, name: bookmarks.defaultName(summary) };
  });
  const bookmarkNow = Date.parse(BOOKMARK_NOW);
  const ages = [0, 30_000, 59_999, 60_000, 5 * 60_000, 59 * 60_000, 3_600_000, 3 * 3_600_000, 23 * 3_600_000 + 59 * 60_000, 50 * 3_600_000, -60_000].map((ago) => ({
    ago,
    text: timeAgo(bookmarkNow - ago, bookmarkNow),
  }));

  // Lower-detail copies (ADR 0007): the level a model is drawn at, from the size of the
  // level drawn now, either side of each maxPoints and of its hysteresis.
  const { MODEL_LEVEL_HYSTERESIS, modelLevel } = await runner.import("/src/config/modelLevels.ts");
  const LOD_SETS = [
    [],
    [{ file: "a-low.glb", maxPoints: 100 }],
    [
      { file: "a-mid.glb", maxPoints: 300 },
      { file: "a-low.glb", maxPoints: 100 },
    ],
  ];
  const modelLevels = LOD_SETS.flatMap((lods, set) =>
    [10, 79.9, 80, 99, 100, 100.1, 239.9, 240, 300, 300.1, 1000].flatMap((diameter) =>
      [0, 1, 2, 3].map((current) => [set, diameter, current, modelLevel(diameter, current, lods)]),
    ),
  );

  // The benchmark's comparable core (ADR 0016): recordings in, the figures both apps report
  // out. Even and uneven paces, paced, no GPU, overlapping GPU spans, either side over budget,
  // and the smallest counts, where a percentile's rank shows.
  const { summarize } = await runner.import("/src/modules/benchmark/frameSummary.ts");
  const { sceneMetrics } = await runner.import("/src/modules/benchmark/benchmarkReport.ts");
  const HZ60 = 1000 / 60;
  const repeat = (count, value) => Array.from({ length: count }, () => value);
  const FRAME_RECORDINGS = [
    {
      name: "even 60 Hz",
      refreshMs: HZ60,
      recording: { intervals: repeat(100, HZ60), cpu: repeat(101, 4.2), gpu: repeat(101, 9.1), skippedCpu: [], durationMs: 1683.3, gpuActiveMs: 919.1, totalCpuMs: 1130.2 },
    },
    {
      name: "uneven",
      refreshMs: HZ60,
      recording: { intervals: [...repeat(90, 16.7), ...repeat(10, 50.1)], cpu: [1, 3], gpu: [8, 10], skippedCpu: [], durationMs: 2004, gpuActiveMs: 18 },
    },
    { name: "two refreshes at 32.5 ms", refreshMs: HZ60, recording: { intervals: [16.7, 32.5], cpu: [2, 2, 2], gpu: [], skippedCpu: [], durationMs: 49.2 } },
    {
      name: "30 fps chosen",
      refreshMs: 1000 / 30,
      recording: { intervals: [33.3, 33.4, 50.1, 66.7], cpu: [5, 5, 5, 5, 5], gpu: [12, 12, 12, 12, 12], skippedCpu: [], durationMs: 183.5, gpuActiveMs: 60 },
    },
    {
      name: "paced, idle",
      refreshMs: HZ60,
      recording: { intervals: [250, 980, 1000], cpu: [3, 3, 3, 3], gpu: [7, 7, 7, 7], skippedCpu: repeat(120, 0.05), durationMs: 2300, gpuActiveMs: 28, totalCpuMs: 41.5 },
    },
    {
      name: "idle, the GPU clocked down",
      refreshMs: HZ60,
      recording: { intervals: [250, 300], cpu: [3, 3, 3], gpu: [28, 29, 27], skippedCpu: repeat(30, 0.05), durationMs: 600, gpuActiveMs: 84, idle: true },
    },
    { name: "CPU-bound, no GPU timer", refreshMs: HZ60, recording: { intervals: [20, 22, 21], cpu: [18, 19, 20, 19], gpu: [], skippedCpu: [], durationMs: 63 } },
    {
      name: "GPU busier",
      refreshMs: HZ60,
      recording: { intervals: [100, 100], cpu: [30, 30, 20], gpu: [5, 5, 5], skippedCpu: [10, 10], durationMs: 500, gpuActiveMs: 15 },
    },
    { name: "one frame", refreshMs: HZ60, recording: { intervals: [], cpu: [4], gpu: [9], skippedCpu: [], durationMs: 16, gpuActiveMs: 9 } },
    { name: "two frames", refreshMs: HZ60, recording: { intervals: [16.6], cpu: [4, 5], gpu: [], skippedCpu: [], durationMs: 33 } },
    {
      name: "GPU over budget on half",
      refreshMs: HZ60,
      recording: { intervals: [33.3, 16.7, 33.3], cpu: [5, 5, 5, 5], gpu: [20, 20, 10, 10], skippedCpu: [], durationMs: 100, gpuActiveMs: 60 },
    },
    { name: "nothing", refreshMs: HZ60, recording: { intervals: [], cpu: [], gpu: [], skippedCpu: [] } },
    // One frame in 400 over budget is 0.25 %, a tie `toFixed` rounds up and `%f` down.
    {
      name: "one in 400 over",
      refreshMs: HZ60,
      recording: { intervals: repeat(399, HZ60), cpu: [...repeat(399, 2), 20], gpu: [], skippedCpu: [], durationMs: 6650 },
    },
  ];
  // The report's rounded figures too, numbers only, after a load of 1.25 s, itself a tie.
  const reported = (entry, summary) =>
    Object.fromEntries(
      Object.entries(
        sceneMetrics({ id: "x", satellites: 74, loadSeconds: 1.25, timedOut: false, idle: entry.recording.idle ?? false, summary, memoryMb: null, memorySource: null, extras: {} }),
      ).filter(([, value]) => value === null || typeof value === "number"),
    );
  const frameSummaries = FRAME_RECORDINGS.map((entry) => {
    const summary = summarize(entry.recording, entry.refreshMs);
    return Object.assign({}, entry, { summary, metrics: reported(entry, summary) });
  });

  // A sweep's plans and tables (ADR 0016): both apps plan the same steps and read the same
  // tables, csv and pasted text from what they measured. Ties on the rounding digit (0.125,
  // 2.675) pin `toFixed`'s rounding; nulls where an app cannot say.
  const plan = await runner.import("/src/modules/benchmark/benchmarkPlan.ts");
  const sweepReport = await runner.import("/src/modules/benchmark/report.ts");
  const benchmarkStatus = await runner.import("/src/modules/benchmark/benchmarkStatus.ts");
  // Every phase, both kinds, durations either side of the switch to minutes, and drift's signs.
  const STATUSES = [
    { phase: "idle", kind: "scenes", index: 0, total: 10, remainingMs: 120_000 },
    { phase: "idle", kind: "sweep", index: 0, total: 1, remainingMs: 6_400 },
    { phase: "idle", kind: "sweep", index: 0, total: 0, remainingMs: 0 },
    { phase: "loading", kind: "scenes", index: 3, total: 7, remainingMs: 89_499 },
    { phase: "loading", kind: "sweep", index: 0, total: 42, remainingMs: 89_500 },
    { phase: "settling", kind: "sweep", index: 5, total: 42, remainingMs: 245_000 },
    { phase: "measuring", kind: "scenes", index: 6, total: 7, remainingMs: 2_500 },
    { phase: "done", kind: "scenes", index: 0, total: 7, remainingMs: 0, driftPct: 0.04 },
    { phase: "done", kind: "sweep", index: 0, total: 7, remainingMs: 0, driftPct: -12.25 },
    { phase: "done", kind: "sweep", index: 0, total: 7, remainingMs: 0, driftPct: null },
    { phase: "cancelled", kind: "scenes", index: 0, total: 7, remainingMs: 0, measured: 3 },
  ];
  const { DEFAULT_OPTIONS } = await runner.import("/src/modules/benchmark/benchmarkRunner.ts");
  const PLAN_SPECS = [
    { satelliteCounts: [1000, 0, 100, 100, -5, 2.5], componentSets: plan.CUMULATIVE_COMPONENT_SETS.slice(0, 3), clockMultipliers: [1, 100, 0, 100] },
    { satelliteCounts: [0, 50], componentSets: [["Point"]], repeatFirstStep: false },
    { satelliteCounts: [7], componentSets: [[]] },
  ];
  const sweepResult = (fields) =>
    Object.assign(
      {
        clock: 1,
        repeat: false,
        componentInstances: {},
        buildMs: 0,
        clearMs: 0,
        frames: 120,
        fps: 60,
        frameMs: 16.67,
        cpuP95Ms: null,
        gpuMs: null,
        gpuP95Ms: null,
        overBudgetPct: 0,
        loadPct: null,
        cpuBusyPct: null,
        cpuTotalPct: null,
        heapMb: null,
        heapPeakMb: null,
        footprintMb: null,
        footprintTotalMb: null,
        footprintWorkerMb: null,
        extras: {},
      },
      fields,
      { components: fields.components, componentsDrawn: fields.componentsDrawn ?? fields.components, visible: fields.visible ?? fields.satelliteCount },
    );
  const SWEEP_RUNS = [
    {
      name: "web isolated with heap, gpu and a repeat",
      results: [
        [0, ["Point"], 0.64, 52.4, 3.1],
        [100, ["Point"], 0.96, 57.71, 3.3],
        [500, ["Point"], 1.21, 79.3, 3.6],
        [1000, ["Point"], 2.675, 106.125, 4.2],
        [0, ["Point", "Label"], 0.7, 53, 3.2],
        [100, ["Point", "Label"], 1.8, 60.2, 3.5],
        [500, ["Point", "Label"], 4.9, 84.6, 4.1],
        [1000, ["Point", "Label"], 8.125, 112.9, 5.05],
      ]
        .map(([satelliteCount, components, cpuMs, heap, gpu]) =>
          sweepResult({
            satelliteCount,
            components,
            cpuMs,
            cpuP95Ms: cpuMs * 1.3,
            heapMb: heap,
            heapPeakMb: heap + 12.5,
            gpuMs: gpu,
            gpuP95Ms: gpu * 1.25,
            loadPct: gpu * 10,
            cpuBusyPct: cpuMs * 6,
            buildMs: satelliteCount * 1.45,
            clearMs: 3.3,
            extras: { tick_ms: cpuMs / 2, render_ms: cpuMs / 2, entities: satelliteCount },
          }),
        )
        .concat([
          sweepResult({
            satelliteCount: 0,
            components: ["Point"],
            repeat: true,
            cpuMs: 0.71,
            heapMb: 49,
            gpuMs: 3,
            buildMs: 12,
            extras: { tick_ms: 0.3, render_ms: 0.41, entities: 0 },
          }),
        ]),
    },
    {
      name: "native clock sweep, total CPU, absolute memory, no heap",
      results: [1, 10, 100, 1000].flatMap((clock) =>
        [0, 500, 5000].map((satelliteCount) =>
          sweepResult({
            satelliteCount,
            components: ["Point", "Orbit"],
            clock,
            cpuMs: 0.3 + satelliteCount * 0.0001,
            cpuP95Ms: 0.5 + satelliteCount * 0.0001,
            cpuTotalPct: 2 + (satelliteCount / 1000) * Math.log10(clock * 10) * 3.33,
            gpuMs: 3.4 + satelliteCount * 0.0002,
            fps: clock === 1000 && satelliteCount === 5000 ? 44.8 : 60,
            overBudgetPct: clock === 1000 && satelliteCount === 5000 ? 33.9 : 0,
            cpuBusyPct: 2.5,
            footprintMb: 150 + satelliteCount * 0.0525,
            buildMs: 300 + satelliteCount * 0.1,
            extras: { gpu_memory_mb: 80 + satelliteCount / 100, buffer_wait_ms: null },
          }),
        ),
      ),
    },
    {
      name: "a capped component and a thin row",
      results: [
        sweepResult({
          satelliteCount: 0,
          components: ["Point", "Label"],
          componentsDrawn: ["Point"],
          cpuMs: 1,
          gpuMs: 49,
          gpuP95Ms: 52,
          loadPct: 99,
          cpuBusyPct: 7.1,
        }),
        sweepResult({
          satelliteCount: 100,
          components: ["Point", "Label"],
          componentsDrawn: ["Point"],
          visible: 101,
          cpuMs: 1.5,
          gpuMs: 51,
          frames: 7,
        }),
        sweepResult({ satelliteCount: 100, components: ["Point"], cpuMs: 0.125, gpuMs: 2 }),
      ],
    },
    { name: "nothing measured", results: [] },
  ];
  const sweepRunOf = (entry) => ({
    results: entry.results,
    startedAtIso: "2026-11-07T12:00:00.000Z",
    spec: { satelliteCounts: [0, 100], componentSets: [["Point"]] },
    environment: { app_version: "test" },
    options: { warmupMs: 2000, sampleMs: 4000 },
    catalogSize: 16762,
    cancelled: false,
  });
  const sweep = {
    generatedBy: "scripts/parity/generate.mjs",
    defaults: {
      satelliteCounts: plan.DEFAULT_SATELLITE_COUNTS,
      quickSatelliteCounts: plan.QUICK_SATELLITE_COUNTS,
      clockMultipliers: plan.DEFAULT_CLOCK_MULTIPLIERS,
      cumulativeComponentSets: plan.CUMULATIVE_COMPONENT_SETS,
      isolatedComponentSets: plan.ISOLATED_COMPONENT_SETS,
      clockComponentSets: plan.CLOCK_COMPONENT_SETS,
      warmupMs: DEFAULT_OPTIONS.warmupMs,
      sampleMs: DEFAULT_OPTIONS.sampleMs,
      minTrustworthyFrames: sweepReport.MIN_TRUSTWORTHY_FRAMES,
      named: plan.NAMED_SWEEPS,
      groundStation: plan.SWEEP_GROUND_STATION,
    },
    statuses: STATUSES.map((status) => ({ status, line: benchmarkStatus.statusLine(status) })),
    // Either side of the millisecond, both signs, and what has no first step.
    drifts: [
      [0.3, 0.25],
      [10, 11.5],
      [12, 10.9],
      [2, 3],
      [0, 5],
      [null, 4],
    ].map(([first, repeated]) => ({ first, repeated, shown: benchmarkStatus.shownDrift(first, repeated) })),
    plans: PLAN_SPECS.map((spec) => ({ spec, steps: plan.buildPlan(spec), estimateMs: plan.estimateDurationMs(plan.buildPlan(spec), 6000) })),
    runs: SWEEP_RUNS.map((entry) => {
      const run = sweepRunOf(entry);
      return {
        name: entry.name,
        run,
        // Every table, which the csv and the pasted table repeat in their own form.
        report: sweepReport.sweepReport(run),
        thin: sweepReport.thinRows(run).length,
        table: sweepReport.formatTable(run),
        csv: sweepReport.toCsv(run),
      };
    }),
  };

  // Instrument imagery (ADR 0019 to 0024): every entry of the imagery manifest as a record
  // carries it, read as the Imagery tab and the globe read it, and the Map panel's rows of them.
  const { imageryBySatellite } = await runner.import("/worker/src/gp/imagery.ts");
  const manifest = parseYaml(fs.readFileSync(path.join(repoRoot, "worker/src/config/satvis.imagery.yaml"), "utf8"));
  const satelliteNames = new Map([
    ...manifest.satellites.map(({ noradId, name }) => [noradId, name]),
    ...manifest.composites.flatMap(({ satellites }) => satellites.map(({ noradId, name }) => [noradId, name])),
  ]);
  const imagerySatellites = [...imageryBySatellite(manifest, "satvis.imagery.yaml")].map(([noradId, entries]) => {
    const names = [...new Set(entries.map((entry) => entry.instrument))];
    const info = entityInfo.getSatelliteInfo(new Orbit(parsed[0].name, records[0]), "LEO", { instruments: names.map((name) => ({ name })), imagery: entries });
    // A satellite with a geostationary imager's live view is in the GEO group.
    const orbitClass = instrumentImagery.readImageryList(entries).some((entry) => entry.type === "live") ? "GEO" : "LEO";
    return { noradId, name: satelliteNames.get(noradId), orbitClass, entries, instruments: info.instruments.map(({ name, imagery }) => ({ name, imagery })) };
  });
  const imageryListed = instrumentImagery.imageryLayers(
    imagerySatellites.map(({ noradId, name, orbitClass, entries }) => ({ name, satnum: String(noradId), orbitClass, metadata: { imagery: entries } })),
  );
  const imageryRowsByGroup = Object.fromEntries(
    instrumentImagery.IMAGERY_GROUPS.map((group) => [
      group,
      instrumentImagery.imageryRows(imageryListed.filter((layer) => layer.group === group)).map((row) => ({
        key: row.key,
        name: row.name,
        composite: row.composite === true,
        cells: row.cells.map(({ layer, name, extra }) => ({ key: layer.key, name, extra })),
      })),
    ]),
  );
  const imagery = {
    satellites: imagerySatellites,
    layers: imageryListed.map((layer) => ({
      key: layer.key,
      kind: layer.kind,
      token: layer.token,
      group: layer.group,
      type: layer.type,
      name: layer.kind === "satellite" ? layer.satellite : undefined,
      satellites: layer.kind === "composite" ? layer.satellites : undefined,
    })),
    rows: imageryRowsByGroup,
  };

  // Granules (ADR 0023): CMR's and the Data Store's answers read, the catalogues' addresses,
  // overpasses, the sun and the polar projections, the pictures' addresses, and where the
  // clock is among replays.
  const cmrGranules = await runner.import("/src/modules/util/cmrGranules.ts");
  const eumetsatGranules = await runner.import("/src/modules/util/eumetsatGranules.ts");
  const granuleDay = await runner.import("/src/modules/util/granuleDay.ts");
  const polar = await runner.import("/src/modules/util/polarStereographic.ts");
  const granulePictures = await runner.import("/src/modules/granulePictures.ts");
  const { eumetViewCredit } = await runner.import("/src/modules/EumetViewImagery.ts");
  const { GIBS_CREDIT } = await runner.import("/src/modules/GibsImagery.ts");
  const granuleLayers = await runner.import("/src/modules/GranuleLayers.ts");
  const overpassReplay = await runner.import("/src/modules/overpassReplay.ts");
  const passImagery = await runner.import("/src/modules/passImagery.ts");
  const MINUTE_MS = 60 * 1000;
  const cmrEntry = (start, dayNight, polygons = [["14.218523 38.306084 18.426548 66.22702 39.330738 63.761784 34.278229 30.160732 14.218523 38.306084"]]) => ({
    collection_concept_id: "C2208781576-LANCEMODIS",
    time_start: new Date(Date.parse(start)).toISOString(),
    time_end: new Date(Date.parse(start) + 6 * MINUTE_MS).toISOString(),
    day_night_flag: dayNight,
    polygons,
  });
  const cmrEntries = [
    cmrEntry("2026-11-20T09:54:00Z", "DAY"),
    cmrEntry("2026-11-20T09:54:00Z", "BOTH"),
    cmrEntry("2026-11-20T09:54:00Z", "NIGHT"),
    cmrEntry("2026-11-20T09:54:00Z", "UNSPECIFIED"),
    cmrEntry("2026-11-20T21:54:00Z", "UNSPECIFIED"),
    cmrEntry("2026-11-19T19:00:00Z", "UNSPECIFIED", [
      ["-52.09473 170.92676 -55.43262 180 -42.13379 180 -52.09473 170.92676"],
      [
        "-19.97949 -169.02441 -32.27832 -174.1543 -42.13379 -180 -55.43262 -180 -59.09082 -162.30371 -59.95508 -142.99414 -45.34473 -143.42871 -25.74902 -141.63477 -23.50293 -155.42871 -19.97949 -169.02441",
      ],
    ]),
    cmrEntry("2026-11-19T19:10:00Z", "UNSPECIFIED", [["-90 -180 -90 0 -90 180 -55.4 180 -67.6 101.4 -85.4 4.7 -69.5 -140.4 -55.4 -180 -90 -180"]]),
    { ...cmrEntry("2026-11-20T09:54:00Z", "DAY"), polygons: [["1 2 3"]] },
    { ...cmrEntry("2026-11-20T09:54:00Z", "DAY"), time_start: "yesterday" },
    { ...cmrEntry("2026-11-20T09:54:00Z", "DAY"), polygons: undefined },
    null,
  ].map((entry) => ({ entry, granule: cmrGranules.parseGranule(entry) ?? null }));
  const { SPLIT: splitGeometry } = await runner.import("/src/modules/util/eumetsatGranules.fixtures.ts");
  const dataStoreFeature = (start, geometry, end = new Date(Date.parse(start) + 3 * MINUTE_MS).toISOString()) => ({
    type: "Feature",
    geometry,
    properties: { date: `${start}/${end}` },
  });
  const dataStoreFeatures = [
    dataStoreFeature("2026-11-20T21:55:48Z", splitGeometry),
    dataStoreFeature("2026-11-20T10:00:00.123456Z", {
      type: "Polygon",
      coordinates: [
        [
          [10, 40],
          [20, 40],
          [20, 50],
          [10, 50],
          [10, 40],
        ],
      ],
    }),
    dataStoreFeature("2026-11-20T21:55:48Z", { type: "Point", coordinates: [0, 0] }),
    { properties: { date: "yesterday" }, geometry: splitGeometry },
  ].map((feature) => ({ feature, granule: eumetsatGranules.parseDataStoreGranule(feature) ?? null }));
  const queries = [
    { collections: ["C2208781576-LANCEMODIS", "C2105084593-LAADS"], start: Date.parse("2026-11-20T08:00:00Z"), end: Date.parse("2026-11-20T12:00:00Z") },
    {
      collections: ["C2021957657-LPCLOUD"],
      platform: "LANDSAT-8",
      start: Date.parse("2026-10-21T00:00:00Z"),
      end: Date.parse("2026-11-20T00:00:00.500Z"),
      point: { latitude: 48.1351, longitude: 11.582 },
    },
    { collections: ["C2208781576-LANCEMODIS"], start: Date.parse("2026-08-22T00:00:00Z"), end: Date.parse("2026-11-20T00:00:00Z"), newest: 36 },
  ];
  const dataStoreQueries = [
    { collections: ["EO:EUM:DAT:0409"], platform: "Sentinel-3A", start: Date.parse("2026-11-19T00:00:00Z"), end: Date.parse("2026-11-20T00:00:00Z") },
    {
      collections: ["EO:EUM:DAT:0409"],
      platform: "Sentinel-3B",
      start: Date.parse("2026-10-21T00:00:00Z"),
      end: Date.parse("2026-11-20T00:00:00Z"),
      point: { latitude: -33.9249, longitude: 18.4241 },
    },
    { collections: ["EO:EUM:DAT:0409"], start: 0, end: Date.parse("2026-11-20T00:00:00Z"), newest: 36 },
  ];
  const sampleGranule = (start, minutes, outline, day = true) => ({
    start: Date.parse(start),
    end: Date.parse(start) + minutes * MINUTE_MS,
    day,
    outline: outline.map(([latitude, longitude]) => ({ latitude, longitude })),
  });
  const sampleGranules = [
    sampleGranule("2026-11-20T09:54:00Z", 6, [
      [14.2, 38.3],
      [18.4, 66.2],
      [39.3, 63.8],
      [34.3, 30.2],
      [14.2, 38.3],
    ]),
    sampleGranule("2026-11-20T10:00:00Z", 6, [
      [34.3, 30.2],
      [39.3, 63.8],
      [60.1, 70.4],
      [52.5, 20.1],
      [34.3, 30.2],
    ]),
    sampleGranule(
      "2026-11-20T10:06:59Z",
      6,
      [
        [52.5, 20.1],
        [60.1, 70.4],
        [80.2, 120.4],
        [70.3, -10.2],
        [52.5, 20.1],
      ],
      false,
    ),
    sampleGranule("2026-11-20T11:40:00Z", 6, [
      [-10, 175],
      [-12, -175],
      [10, -172],
      [12, 178],
      [-10, 175],
    ]),
    sampleGranule("2026-11-20T11:46:30Z", 1, [
      [1.5, 10.25],
      [1.5, 11.65],
      [2.9, 11.65],
      [2.9, 10.25],
      [1.5, 10.25],
    ]),
  ];
  const sunInstants = ["2026-11-20T09:54:00Z", "2026-06-21T12:00:00Z", "2026-03-20T00:00:00Z"];
  const sunPoints = [
    [0, 0],
    [48.1, 11.6],
    [-33.9, 18.4],
    [78.2, 15.6],
    [-77.8, 166.7],
  ];
  const granulePicturesCases = [
    [{ provider: "gibs", layer: "VIIRS_NOAA20_CorrectedReflectance_TrueColor_Granule", frame: "granule" }, "EPSG:4326"],
    [{ provider: "gibs", layer: "MODIS_Terra_CorrectedReflectance_TrueColor", frame: "day" }, "EPSG:4326"],
    [{ provider: "eumetview", layer: "copernicus:sentinel3a_olci_l1_rgb_fullres", frame: 25 * MINUTE_MS }, "EPSG:3995"],
  ].map(([pictures, srs]) => {
    const start = Date.parse("2026-11-20T23:58:30.250Z");
    const bounds = { west: -10.1234, south: 20.5, east: 12.25, north: 41.0005 };
    return { pictures, start, bounds, width: 1024, height: 600, srs, url: instrumentImagery.granulePictureUrl(pictures, start, bounds, 1024, 600, srs) };
  });
  const granulePreviews = granulePicturesCases.map(({ pictures, start }) => {
    const preview = { provider: pictures.provider, layer: pictures.layer, format: "jpeg", daily: pictures.frame === "day", pictures, granule: start };
    const centre = { latitude: 63.4, longitude: 170 };
    return {
      preview,
      centre,
      halfWidthDeg: 20,
      nowMs: Date.parse("2026-11-22T03:00:00Z"),
      url: instrumentImagery.imageryPreviewUrl(preview, instrumentImagery.previewBounds(centre, 20), new Date("2026-11-22T03:00:00Z")),
    };
  });
  // Steps of a replay, over two stations, and the clock before, at and after each.
  const steps = [
    { start: Date.parse("2026-11-18T10:00:00Z"), end: Date.parse("2026-11-18T10:12:00Z"), on: true },
    { start: Date.parse("2026-11-19T09:40:00Z"), end: Date.parse("2026-11-19T09:52:00Z"), on: false },
    { start: Date.parse("2026-11-19T09:40:00Z"), end: Date.parse("2026-11-19T09:52:00Z"), on: true },
    { start: Date.parse("2026-11-20T11:00:00Z"), end: Date.parse("2026-11-20T11:06:00Z"), on: true },
  ];
  const placeTimes = [
    Date.parse("2026-11-17T00:00:00Z"),
    ...steps.flatMap(({ start, end }) => [start - 6 * MINUTE_MS, start - 5 * MINUTE_MS, start - 4 * MINUTE_MS, end, end + 10 * MINUTE_MS, end + 10 * MINUTE_MS + 1]),
    Date.parse("2026-11-21T00:00:00Z"),
  ];
  const replayPlaces = placeTimes.map((time) => {
    const place = overpassReplay.replayPlace(
      steps,
      time,
      (item) => overpassReplay.stationReplay(item, { latitude: 0, longitude: 0 }, "X"),
      (item) => item.on,
    );
    const index = (item) => (item === undefined ? null : steps.indexOf(item));
    return { time, current: index(place.current), previous: index(place.previous), next: index(place.next) };
  });
  const granules = {
    cmrEntries,
    dataStoreFeatures,
    searchUrls: queries.map((query) => ({ query, url: cmrGranules.granuleSearchUrl(query) })),
    dataStoreUrls: dataStoreQueries.flatMap((query) => [0, 2].map((page) => ({ query, page, url: eumetsatGranules.dataStoreSearchUrl(query, page) }))),
    samples: sampleGranules.map((granule) => ({
      granule,
      key: cmrGranules.granuleKey(granule),
      extent: cmrGranules.granuleExtent(granule),
      centre: overpassReplay.granuleCentre(granule),
      probe: granulePictures.probeBounds(granule),
      // The native app keeps every picture.
      plateCarree: granuleLayers.plateCarreeCut(cmrGranules.granuleExtent(granule), true),
      polar: granuleLayers.polarCut(granule),
    })),
    overpasses: cmrGranules
      .groupOverpasses(sampleGranules)
      .map((overpass) => ({ start: overpass.start, end: overpass.end, count: overpass.granules.length, day: overpassReplay.isDayOverpass(overpass) })),
    sun: sunInstants.flatMap((instant) =>
      sunPoints.map(([latitude, longitude]) => ({ instant, point: { latitude, longitude }, elevation: granuleDay.sunElevation({ latitude, longitude }, Date.parse(instant)) })),
    ),
    polar: [polar.ARCTIC, polar.ANTARCTIC].map((projection) => ({
      projection,
      radiusScale: polar.radiusScale(projection),
      points: sunPoints.map(([latitude, longitude]) => ({
        point: { latitude, longitude },
        projected: polar.toPolar(projection, { latitude: projection.pole * Math.abs(latitude), longitude }),
      })),
    })),
    pictureUrls: granulePicturesCases,
    previews: granulePreviews,
    replayPlaces: { steps, places: replayPlaces },
    leadMs: overpassReplay.REPLAY_LEAD_MS,
    afterOverpassMs: overpassReplay.AFTER_OVERPASS_MS,
    // As GranuleLayers.ts credits a fill's picture.
    pictureCredits: [
      { provider: "gibs", layer: "VIIRS_NOAA20_CorrectedReflectance_TrueColor_Granule" },
      { provider: "eumetview", layer: "copernicus:olci_l1_rgb_fulres" },
      { provider: "eumetview", layer: "eps:metop_avhrr_rgb" },
      { provider: "eumetview", layer: "msg_fes:rgb_naturalcolor" },
      { provider: "eumetview", layer: "mtg_fd:rgb_truecolour" },
      { provider: "eumetview", layer: "other:layer" },
    ].map((pictures) => Object.assign(pictures, { year: 2026, credit: pictures.provider === "gibs" ? GIBS_CREDIT : eumetViewCredit(pictures.layer, 2026) })),
  };
  const passImageryCases = [
    [true, true, undefined],
    [true, true, [true, true]],
    [true, true, [true, false]],
    [true, true, [false, false]],
    [true, false, [true]],
    [false, true, [true]],
  ].map(([day, pictured, pixels]) => {
    const layer = { token: "gibs:L", provider: "gibs", layer: "L", granules: ["C1-X"], ...(pictured && { pictures: { provider: "gibs", layer: "L", frame: "granule" } }) };
    const entry = { pair: "p", satellite: "S", station: "T", layer, overpass: { start: 0, end: 1, granules: [] }, day };
    return { day, pictured, pixels: pixels ?? null, imagery: passImagery.passImagery(entry, pixels) };
  });
  // A satellite S over stations T and U, and X over T, in minutes from 2026-11-20T00:00Z.
  const tableT0 = Date.parse("2026-11-20T00:00:00Z");
  const minutes = (value) => tableT0 + value * MINUTE_MS;
  const tablePasses = [
    ["S", "T", 0, 10],
    ["S", "T", 100, 110],
    ["S", "T", 300, 310],
    ["S", "U", 0, 10],
  ].map(([name, groundStationName, start, end]) => ({ name, groundStationName, start: minutes(start), end: minutes(end) }));
  const tableRecorded = [
    ["S", "T", 1, 9, true],
    ["S", "T", 101, 108, true],
    ["S", "T", 99, 105, true],
    ["S", "T", -200, -190, false],
    ["S", "T", -100, -90, true],
    ["S", "T", 500, 510, true],
    ["S", "U", 2, 8, true],
    ["X", "T", -50, -40, true],
    ["X", "T", -50, -40, true],
  ].map(([satellite, station, start, end, day], index) => ({
    pair: `${satellite}|${station}|${index}`,
    satellite,
    station,
    layer: { token: "gibs:L", provider: "gibs", layer: "L", granules: ["C1-X"] },
    overpass: { start: minutes(start), end: minutes(end), granules: [] },
    day,
  }));
  const passTableCases = [false, true].map((showPast) => {
    const rows = tablePasses.map((pass, index) => ({ key: `pass-${index}`, startMs: pass.start }));
    const table = passImagery.passTable(rows, tablePasses, tableRecorded, { nowMs: minutes(200), showPast, subject: "station" });
    return {
      showPast,
      rows: table.map((row) => ({
        pass: row.key.startsWith("pass-") ? Number(row.key.slice(5)) : null,
        recorded: row.recorded === undefined ? null : tableRecorded.indexOf(row.recorded),
      })),
    };
  });
  const formatCases = {
    agesInWords: [0, 59 * 60_000, 3_600_000, 2 * 3_600_000, 23 * 3_600_000 + 59 * 60_000, 24 * 3_600_000, 50 * 3_600_000].map((ago) => ({
      ago,
      text: formats.timeAgoInWords(bookmarkNow - ago, bookmarkNow),
    })),
    dates: ["2026-06-19", "2026-11-02T00:00:00Z", "2002-07-04"].map((iso) => ({ iso, text: formats.formatDate(iso) })),
  };

  // What the custom satellites dialog makes of each paste: the satellites it would add,
  // as its rows list them and where each is 90 minutes on, and why it drops the rest.
  const customSatellites = await runner.import("/src/modules/customSatellites.ts");
  // Read from the source: the composable needs the stores and the globe.
  const SHOW_CAP = Number(/export const SHOW_CAP = (\d+);/.exec(fs.readFileSync(path.join(repoRoot, "src/composables/useCatalogFilters.ts"), "utf8"))[1]);
  const inputRecords = JSON.parse(input);
  const customPastes = [
    { text: `MY ISS\n${CUSTOM_LINE1}\n${CUSTOM_LINE2}` },
    { text: `${CUSTOM_LINE1}\n${CUSTOM_LINE2}` },
    {
      text: `0 MY ISS\r\n${CUSTOM_LINE1}\r\n${CUSTOM_LINE2}\r\n\r\nVANGUARD\n1 00005U 58002B   00179.78495062  .00000023  00000-0  28098-4 0  4753\n2 00005  34.2682 348.7242 1859667 331.7664  19.3264 10.82419157413667`,
    },
    { text: `   \n${CUSTOM_LINE1}\n${CUSTOM_LINE2}\n` },
    { text: JSON.stringify([CUSTOM_OMM]) },
    {
      text: JSON.stringify(
        inputRecords.filter((record) => ["GPS BIIR-5  (PRN 22)", "GOES 19", "POLAR"].includes(record.OBJECT_NAME)),
        null,
        2,
      ),
    },
    { text: JSON.stringify({ OBJECT_NAME: "  MY TLE ", TLE_LINE1: CUSTOM_LINE1, TLE_LINE2: CUSTOM_LINE2, metadata: { model: "x" } }) },
    { text: JSON.stringify([{ OBJECT_NAME: null, TLE_LINE1: CUSTOM_LINE1, TLE_LINE2: CUSTOM_LINE2 }]) },
    { text: CUSTOM_CSV },
    { text: `\uFEFF${CUSTOM_CSV}\r\n${CUSTOM_CSV_ROW.replace("MY ISS", "OTHER ISS")}\r\n` },
    {
      text: [CUSTOM_CSV, CUSTOM_CSV_ROW.replace("MY ISS", '"MY ISS, COPY"'), CUSTOM_CSV_ROW.replace("MY ISS", "MY~ISS"), CUSTOM_CSV_ROW.replace("MY ISS", '"QUOTED ""ISS"""')].join(
        "\n",
      ),
    },
    { text: `"OBJECT_NAME", "NORAD_CAT_ID" ,EPOCH\nX,25544,${CUSTOM_OMM.EPOCH}` },
    { text: customXml(customXmlSegment("MY ISS")) },
    {
      text: customXml(customXmlSegment("MY &amp; ISS &#x1F680;"), customXmlSegment("ISS &#55296;"), customXmlSegment("ISS &#1114112;"), customXmlSegment("ISS &lt;&#65;&GT;&foo;")),
    },
    { text: customXmlSegment("BARE SEGMENT").replace("<segment>", "<segment id='1'>") },
    { text: `<OBJECT_NAME>NO SEGMENT</OBJECT_NAME><EPOCH>${CUSTOM_OMM.EPOCH}</EPOCH><NORAD_CAT_ID>25544</NORAD_CAT_ID>` },
    { text: "<html><body>Not found</body></html>" },
    { text: customKvn("MY ISS") },
    { text: [customKvn("MY ISS [DTC]"), customKvn("ISS TWO").replace("CCSDS_OMM_VERS = 2.0\n", ""), "MEAN_MOTION_DOT = 0.00002284 [rev/day**2]"].join("\r\n") },
    { text: customKvn("BRACKETS").replace("51.6407 [deg]", "51.6407 [x [deg]") },
    { text: customKvn("BRACKETS TWICE").replace("[rev/day]", "[a] [rev/day]") },
    { text: CUSTOM_EPOCHS.map((epoch, index) => customKvn(`EPOCH ${index}`, epoch)).join("\n") },
    { text: "hello" },
    { text: "  " },
    { text: `MY ISS\n${CUSTOM_LINE1}\n${CUSTOM_LINE2}\nBROKEN\n${CUSTOM_LINE1}\n` },
    { text: `ISS (ZARYA)\n${CUSTOM_LINE1}\n${CUSTOM_LINE2}\nMY ISS\n${CUSTOM_LINE1}\n${CUSTOM_LINE2}\nMY ISS\n${CUSTOM_LINE1}\n${CUSTOM_LINE2}`, taken: ["ISS (ZARYA)"] },
    { text: `MY ISS\n${CUSTOM_LINE1.replace("18342", "AB342")}\n${CUSTOM_LINE2}` },
    { text: `MY ISS\n${CUSTOM_LINE1}\n${CUSTOM_LINE2.replace("0005166", "       ")}` },
    { text: `MY ISS\n${CUSTOM_LINE1.slice(0, 33)}  abc     ${CUSTOM_LINE1.slice(43)}\n${CUSTOM_LINE2}` },
    { text: `MY ISS\n${CUSTOM_LINE1}\n${CUSTOM_LINE2.replace("51.6407", "51.64xx")}` },
    { text: customOmm({ MEAN_MOTION: undefined, INCLINATION: "" }) },
    { text: customOmm({ ECCENTRICITY: "1.5" }) },
    { text: customOmm({ EPOCH: "2018-12-08T16:38:60" }) },
    { text: customOmm({ EPOCH: 1544287120 }) },
    { text: customOmm({ NORAD_CAT_ID: null }) },
    { text: customOmm({ NORAD_CAT_ID: 25544, OBJECT_ID: 7, MEAN_MOTION: 15.54069892, ECCENTRICITY: 5.166e-4 }) },
    { text: customOmm({ NORAD_CAT_ID: "00025544" }) },
    { text: customOmm({ OBJECT_NAME: "" }) },
    { text: customOmm({ OBJECT_NAME: "   ", NORAD_CAT_ID: undefined }) },
    { text: customOmm({ OBJECT_NAME: "MY ISS \\uDFFF" }).replace("\\\\uDFFF", "\\uDFFF") },
    { text: customOmm({ OBJECT_NAME: "MY ISS \\uD83D\\uDE80" }).replaceAll("\\\\u", "\\u") },
    { text: customOmm({ MEAN_MOTION_DOT: "abc", MEAN_MOTION_DDOT: null }) },
    { text: customOmm({ BSTAR: "abc" }) },
    { text: customOmm({ BSTAR: "", MEAN_MOTION_DOT: "" }) },
    { text: customOmm({ MEAN_MOTION: "0xF", INCLINATION: " 51.6407\u00A0", ECCENTRICITY: ".0005166", RA_OF_ASC_NODE: "+229.0798", ARG_OF_PERICENTER: "1.248351e2" }) },
    { text: customOmm({ MEAN_MOTION: "Infinity" }) },
    { text: customOmm({ MEAN_MOTION: true, INCLINATION: [51.6407] }) },
    { text: `[{"OBJECT_NAME": "BROKEN",]` },
    { text: `[{"OBJECT_NAME": 5}, 1, "x", null, [1, 2], ${customOmm({ OBJECT_NAME: "AFTER" })}]` },
  ];
  const customCases = customPastes.map(({ text, taken = [] }) => {
    const { records: added, problems } = customSatellites.parseCustomElements(text, (name) => taken.includes(name));
    return {
      text,
      taken,
      satellites: added.map((record) => {
        const satrec = gp.createSatrec(record);
        const instantMs = Math.round((satrec.jdsatepoch - 2440587.5) * 1440) * MS_PER_MINUTE + 90 * MS_PER_MINUTE;
        const { x, y, z } = satellitejs.propagate(satrec, new Date(instantMs)).position;
        // As the dialog's rows list them (CatalogCustomDialog.vue's customRowOf).
        const epochMs = gp.epochMsOf(record);
        return {
          name: gp.recordName(record).toWellFormed(),
          satnum: gp.recordSatnum(record),
          orbitClass: gp.orbitClassOf(record),
          epoch: Number.isFinite(epochMs) ? new Date(epochMs).toISOString().slice(0, 16).replace("T", " ") : "unknown",
          instant: new Date(instantMs).toISOString(),
          temePositionKm: [x, y, z],
        };
      }),
      // A Swift string holds a lone surrogate as U+FFFD.
      problems: problems.map((problem) => problem.toWellFormed()),
    };
  });

  const output = {
    generatedBy: "scripts/parity/generate.mjs",
    parsed,
    propagation,
    grids,
    details,
    imageryPreviews,
    wavebandStrips,
    stations: [...STATIONS, ...edgeStations],
    passes,
    passEdges,
    presentation,
    countdowns,
    compassPoints,
    greenwichHourAngle: hourAngles,
    visibility: { sunDirections, shadows, verdicts },
    lockCard: { labels: skyCard.VISIBILITY_LABEL, positions: lockPositions },
    weekdayDates,
    // The Satellites list's groups, A to Z as `localeCompare` has them (useSatelliteBrowser.ts).
    groupOrder: GROUP_NAMES.toSorted((a, b) => a.localeCompare(b)),
    bookmarks: { now: BOOKMARK_NOW, summaries, ages, openedLimit: bookmarks.OPENED_LIMIT },
    // Each case is [lodSets index, diameter, current level, level].
    modelLevels: { hysteresis: MODEL_LEVEL_HYSTERESIS, lodSets: LOD_SETS, cases: modelLevels },
    links: { vocabulary, presets: PRESETS, defaults: globalDefaults, fieldKinds, cases: links, sanitized, pixelRatioLadders, layerStacks },
    imagery,
    granules,
    passImagery: passImageryCases,
    passTable: { passes: tablePasses, recorded: tableRecorded, nowMs: minutes(200), cases: passTableCases },
    imageryFormats: formatCases,
    customSatellites: { showCap: SHOW_CAP, cases: customCases },
  };
  fixture(outputPath, `${JSON.stringify(output, null, 2)}\n`);
  fixture(trackingFramesPath, `${JSON.stringify({ generatedBy: "scripts/parity/generate.mjs", frames: trackingFrames }, null, 2)}\n`);
  fixture(frameSummariesPath, `${compactJson({ generatedBy: "scripts/parity/generate.mjs", cases: frameSummaries })}\n`);
  fixture(sweepPath, `${compactJson(sweep)}\n`);

  const tables = {
    generatedBy: "scripts/parity/generate.mjs",
    satcat: {
      launchSite: satcatCodes.SATCAT_LAUNCH_SITE,
      opsStatus: satcatCodes.SATCAT_OPS_STATUS,
      orbitType: satcatCodes.SATCAT_ORBIT_TYPE,
    },
    gcat: { category: gcatCodes.GCAT_CATEGORY, class: gcatCodes.GCAT_CLASS },
    // `{satnum}` stands where the catalog number goes.
    externalLinks: externalLinks("{satnum}"),
    // By the name a record's `imagery` entry carries; `{layer}` and `{end}` stand where its own go.
    imageryProviders: IMAGERY_PROVIDERS,
    // The Instruments tab's band strip, shortest wavelength first.
    wavebandColumns: WAVEBAND_COLUMNS,
    bookmarks: {
      // The parameters the web app's stores own but the viewer's, which a bookmark keeps
      // and the rest of a link carries past it. Read from the stores' urlsync configs:
      // creating the stores here would need the router and the globe.
      ownedParams: ["sat", "cesium"]
        .flatMap((store) => [...fs.readFileSync(path.join(repoRoot, `src/stores/${store}.ts`), "utf8").matchAll(/\burl: "([a-z]+)"/g)].map((match) => match[1]))
        .filter((param) => !VIEWER_PARAMS.has(param)),
    },
  };
  fixture(tablesPath, `${JSON.stringify(tables, null, 2)}\n`);
} finally {
  await server.close();
}
