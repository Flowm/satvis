import { JulianDate, TimeInterval, TimeIntervalCollection } from "@cesium/core";
import dayjs from "dayjs";
import utc from "dayjs/plugin/utc";

import type { SwathExtents } from "@/config/satelliteMetadata";
import { formatFixed, formatLocale } from "@/modules/util/formats";
import type { PassPredictorSource, WorkerPass } from "@/modules/util/passSource";

import type { GroundStationPosition } from "./Orbit";
import { compassPoint } from "./skyGeometry";

dayjs.extend(utc);

export type Pass = WorkerPass;

export interface GroundStation {
  name: string;
  position: GroundStationPosition;
}

/** One rendered row of the passes table in the entity info panel. */
export interface PassRow {
  key: string;
  name: string;
  countdown: string;
  startLabel: string;
  endLabel: string;
  /** Max elevation (elevation mode) or min distance (swath mode). */
  primary: string;
  /** Azimuth at apex (elevation mode) or swath width (swath mode). */
  secondary: string;
  /** Epoch ms. The row's identity: the panel matches passes by start time, not by index. */
  startMs: number;
}

interface PassWindow {
  start: JulianDate;
  stop: JulianDate;
  stopPrediction: JulianDate;
}

/**
 * Pass prediction for one satellite. Setting `groundStations` or `mode`
 * invalidates the window. Prediction runs off-thread (8 ms of SGP4 per satellite
 * per station), so `passes(time)` never blocks: a stale read returns the previous
 * list, or nothing at first, and `onChanged` fires when the answer lands.
 */
export class PassPredictor {
  readonly #swath: SwathExtents;

  #groundStations: GroundStation[] = [];

  #mode = "elevation";

  #passes: Pass[] = [];

  #window: PassWindow | undefined;

  readonly #source: PassPredictorSource;

  #requesting = false;

  #pendingTime: JulianDate | undefined;

  /** Bumped by `clear()`; a reply from an older generation is dropped. */
  #generation = 0;

  #listeners = new Set<() => void>();

  passIntervals = new TimeIntervalCollection();

  /** `passIntervals` as start and stop pairs of `secondsKey`, by start. */
  #spans = new Float64Array(0);

  constructor(swath: SwathExtents, source: PassPredictorSource) {
    this.#swath = swath;
    this.#source = source;
  }

  /** Returns an unsubscribe. */
  onChanged(listener: () => void): () => void {
    this.#listeners.add(listener);
    return () => this.#listeners.delete(listener);
  }

  get groundStations(): GroundStation[] {
    return this.#groundStations;
  }

  set groundStations(groundStations: GroundStation[]) {
    this.#groundStations = groundStations;
    this.clear();
  }

  get groundStationAvailable(): boolean {
    return this.#groundStations.length > 0;
  }

  get mode(): string {
    return this.#mode;
  }

  /** Overpass mode: "elevation" (line-of-sight) or "swath" (sensor footprint). */
  set mode(mode: string) {
    if (mode === this.#mode) {
      return;
    }
    this.#mode = mode;
    this.clear();
  }

  /** Recomputes only when `time` leaves the window: ±1 day around the last compute, predicting 4 days ahead. */
  passes(time: JulianDate): Pass[] {
    if (!this.groundStationAvailable) {
      return this.#passes;
    }
    if (this.#covers(time)) {
      return this.#passes;
    }
    this.#request(time);
    return this.#passes;
  }

  /**
   * Tells "no passes" from "not predicted yet". True without a ground station,
   * since there is nothing to wait for.
   */
  settled(time: JulianDate): boolean {
    return !this.groundStationAvailable || this.#covers(time);
  }

  clear(): void {
    this.#window = undefined;
    this.#passes = [];
    this.#generation += 1;
    this.passIntervals = new TimeIntervalCollection();
    this.#spans = new Float64Array(0);
  }

  /**
   * At most one request at a time. A read during a request is not queued, since
   * at a fast clock reads outrun replies; its time is re-asked once afterwards.
   */
  #request(time: JulianDate): void {
    if (this.#requesting) {
      this.#pendingTime = JulianDate.clone(time);
      return;
    }
    this.#requesting = true;
    const generation = this.#generation;
    const window: PassWindow = {
      start: JulianDate.addDays(time, -1, JulianDate.clone(time)),
      stop: JulianDate.addDays(time, 1, JulianDate.clone(time)),
      stopPrediction: JulianDate.addDays(time, 4, JulianDate.clone(time)),
    };
    void this.#source
      .passes({
        mode: this.#mode,
        stations: this.#groundStations.map((station) => ({ name: station.name, position: station.position })),
        startEpochMs: JulianDate.toDate(window.start).getTime(),
        endEpochMs: JulianDate.toDate(window.stopPrediction).getTime(),
        swath: this.#swath,
      })
      .then((passes) => {
        if (generation !== this.#generation || passes === undefined) {
          return;
        }
        this.#apply(window, passes);
      })
      .finally(() => {
        this.#requesting = false;
        const pending = this.#pendingTime;
        this.#pendingTime = undefined;
        // Without the coverage check every reply spawned another prediction, forever.
        if (pending && !this.#covers(pending)) {
          this.#request(pending);
        }
      });
  }

  /**
   * Whether `time` falls in a pass, as `passIntervals.contains` has it. Every satellite's
   * ground station link asks every frame, and walking the collection's intervals and
   * their dates missed the cache: 2.2 ms a frame at 3,000 satellites.
   */
  inPass(time: JulianDate): boolean {
    const spans = this.#spans;
    const key = secondsKey(time);
    let low = 0;
    let high = spans.length / 2 - 1;
    while (low <= high) {
      const middle = (low + high) >> 1;
      if (key < spans[middle * 2]!) {
        high = middle - 1;
      } else if (key > spans[middle * 2 + 1]!) {
        low = middle + 1;
      } else {
        return true;
      }
    }
    return false;
  }

  /** Without a TimeInterval: every satellite's ground station link asks it every frame. */
  #covers(time: JulianDate): boolean {
    return this.#window !== undefined && JulianDate.lessThanOrEquals(this.#window.start, time) && JulianDate.lessThanOrEquals(time, this.#window.stop);
  }

  #apply(window: PassWindow, passes: Pass[]): void {
    this.#window = window;
    this.#passes = passes;
    this.passIntervals = new TimeIntervalCollection(
      passes.map(
        (pass) =>
          new TimeInterval({
            start: JulianDate.fromDate(new Date(pass.start)),
            stop: JulianDate.fromDate(new Date(pass.end)),
          }),
      ),
    );
    const intervals = this.passIntervals;
    this.#spans = new Float64Array(intervals.length * 2);
    for (let index = 0; index < intervals.length; index += 1) {
      const interval = intervals.get(index)!;
      this.#spans[index * 2] = secondsKey(interval.start);
      this.#spans[index * 2 + 1] = secondsKey(interval.stop);
    }
    this.#listeners.forEach((listener) => listener());
  }
}

/** Orders as the dates do: TAI seconds, told apart to 30 microseconds. */
function secondsKey(time: JulianDate): number {
  return time.dayNumber * 86_400 + time.secondsOfDay;
}

export function stationPassesSettled(predictors: readonly PassPredictor[], time: JulianDate): boolean {
  return predictors.every((predictor) => predictor.settled(time));
}

/** The last `stationPasses` merge: the predictors' lists it read, and every pass over the station from them, by start. */
let merged: { stationName: string; lists: readonly Pass[][]; passes: Pass[] } | undefined;

/**
 * Passes over the named station starting within `deltaHours`, sorted by start time. Runs
 * every second while a station is selected, over every satellite's passes; the merge is
 * kept until a predictor's list changes, which at 12,000 satellites took 75 ms of every
 * second to redo.
 */
export function stationPasses(predictors: PassPredictor[], time: JulianDate, stationName: string, deltaHours = 48): Pass[] {
  const before = JulianDate.toDate(time).getTime() + deltaHours * 3_600_000;
  // Asked of every predictor each time: a read outside its window starts the next prediction.
  const lists = predictors.map((predictor) => predictor.passes(time));
  if (!merged || merged.stationName !== stationName || merged.lists.length !== lists.length || lists.some((list, index) => list !== merged!.lists[index])) {
    const found: Pass[] = [];
    for (const list of lists) {
      for (const pass of list) {
        if (pass.groundStationName === stationName) {
          found.push(pass);
        }
      }
    }
    merged = { stationName, lists, passes: found.toSorted((a, b) => a.start - b.start) };
  }
  // By start, so the passes before the cut-off are a prefix.
  const { passes } = merged;
  let low = 0;
  let high = passes.length;
  while (low < high) {
    const middle = (low + high) >> 1;
    if (passes[middle]!.start < before) {
      low = middle + 1;
    } else {
      high = middle;
    }
  }
  return passes.slice(0, low);
}

/** Ongoing and upcoming passes, or all of them with `showPast`. */
export function filterPasses(passes: Pass[], time: JulianDate, showPast: boolean): Pass[] {
  if (showPast) {
    return passes;
  }
  const start = JulianDate.toDate(time).getTime();
  return passes.filter((pass) => pass.end > start);
}

/** Two digits. */
const twoDigits = (value: number): string => (value < 10 ? `0${value}` : String(value));

/** "HH:mm:ss" in UTC, as dayjs formats it, at a ninth of the cost: a pass table formats two a row a second. */
export function utcClock(epochMs: number): string {
  const at = new Date(epochMs);
  return `${twoDigits(at.getUTCHours())}:${twoDigits(at.getUTCMinutes())}:${twoDigits(at.getUTCSeconds())}`;
}

/** "MM-DD HH:mm:ss" in UTC; see `utcClock`. */
export function utcDayClock(epochMs: number): string {
  const at = new Date(epochMs);
  return `${twoDigits(at.getUTCMonth() + 1)}-${twoDigits(at.getUTCDate())} ${utcClock(epochMs)}`;
}

/** "3 h 27 m", "42 s", "ongoing" or "ended": two units at most, so a distant countdown does not tick every second. */
export function formatCountdown(nowMs: number, pass: Pass): string {
  if (pass.end < nowMs) {
    return "ended";
  }
  if (pass.start <= nowMs) {
    return "ongoing";
  }
  const seconds = Math.floor((pass.start - nowMs) / 1000);
  if (seconds < 60) {
    return `${seconds} s`;
  }
  const minutes = Math.floor(seconds / 60);
  if (minutes < 60) {
    return `${minutes} m ${seconds % 60} s`;
  }
  const hours = Math.floor(minutes / 60);
  if (hours < 24) {
    return `${hours} h ${minutes % 60} m`;
  }
  return `${Math.floor(hours / 24)} d ${hours % 24} h`;
}

/** `Pass.duration` is in milliseconds. */
export function passMinutes(pass: Pass): number {
  return Math.round(pass.duration / 60_000);
}

function hhmmUtc(epochMs: number): string {
  return dayjs.utc(epochMs).format("HH:mm");
}

/** 0..1: max elevation over 90°, or in swath mode how close to the footprint centre the station falls. */
export function passQuality(pass: Pass): number {
  if ("maxElevation" in pass) {
    return Math.min(1, Math.max(0, pass.maxElevation / 90));
  }
  return Math.min(1, Math.max(0, 1 - pass.minDistance / Math.max(1, pass.swathWidth / 2)));
}

export function passSummary(pass: Pass): string {
  const window = `${hhmmUtc(pass.start)}–${hhmmUtc(pass.end)} UTC · ${passMinutes(pass)} min`;
  if ("maxElevation" in pass) {
    return `${window} · ${formatFixed(pass.maxElevation, 0)}° max, apex ${compassPoint(pass.azimuthApex)}`;
  }
  return `${window} · ${formatFixed(pass.minDistance, 0)} km off track, swath ${formatFixed(pass.swathWidth, 0)} km`;
}

/**
 * Changes exactly when `formatCountdown`'s text does, without making the text: a station's
 * table at 12,000 satellites has 120,000 rows, and most countdowns change once a minute or
 * an hour.
 */
function countdownKey(nowMs: number, pass: Pass): number {
  if (pass.end < nowMs) {
    return -2;
  }
  if (pass.start <= nowMs) {
    return -1;
  }
  const seconds = Math.floor((pass.start - nowMs) / 1000);
  if (seconds < 3600) {
    return seconds;
  }
  if (seconds < 86_400) {
    return 3600 + Math.floor(seconds / 60);
  }
  return 1_000_000 + Math.floor(seconds / 3600);
}

/** The last table `toPassRows` made, and what for: the next, a second on, is mostly the same passes. */
let lastRows: { passes: readonly Pass[]; rows: PassRow[]; countdownKeys: Float64Array; nameField: string; mode: string; locale: string } | undefined;

function passRow(pass: Pass, countdown: string, nameField: "name" | "groundStationName", mode: string): PassRow {
  let primary: string;
  let secondary: string;
  if (mode === "swath" && "minDistance" in pass) {
    primary = `${formatFixed(pass.minDistance, 1)}km`;
    secondary = `${formatFixed(pass.swathWidth, 0)}km`;
  } else if ("maxElevation" in pass) {
    primary = `${formatFixed(pass.maxElevation, 0)}°`;
    secondary = `${formatFixed(pass.azimuthApex, 2)}°`;
  } else {
    primary = "";
    secondary = "";
  }
  const name = pass[nameField] ?? "";
  return {
    key: `${name}-${pass.start}-${pass.end}`,
    name,
    countdown,
    startLabel: utcDayClock(pass.start),
    endLabel: utcClock(pass.end),
    primary,
    secondary,
    startMs: pass.start,
  };
}

/** Rows of the last call's passes are carried over, remade only where the countdown changed. Both lists by start, as the tables are. */
export function toPassRows(passes: readonly Pass[], time: JulianDate, nameField: "name" | "groundStationName", mode: string): PassRow[] {
  const nowMs = JulianDate.toDate(time).getTime();
  const locale = formatLocale();
  const last = lastRows?.nameField === nameField && lastRows.mode === mode && lastRows.locale === locale ? lastRows : undefined;
  const rows: PassRow[] = [];
  const countdownKeys = new Float64Array(passes.length);
  let carried = 0;
  for (let index = 0; index < passes.length; index += 1) {
    const pass = passes[index]!;
    const key = countdownKey(nowMs, pass);
    countdownKeys[index] = key;
    if (last) {
      const before = last.passes;
      while (carried < before.length && before[carried] !== pass && before[carried]!.start <= pass.start) {
        carried += 1;
      }
      if (before[carried] === pass) {
        const row = last.rows[carried]!;
        rows.push(last.countdownKeys[carried] === key ? row : { ...row, countdown: formatCountdown(nowMs, pass) });
        carried += 1;
        continue;
      }
    }
    rows.push(passRow(pass, formatCountdown(nowMs, pass), nameField, mode));
  }
  lastRows = { passes, rows, countdownKeys, nameField, mode, locale };
  return rows;
}
