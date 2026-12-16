import { JulianDate } from "@cesium/core";
import type { Viewer } from "@cesium/widgets";

interface PeriodicCallback {
  lastUpdated: JulianDate;
  interval: number;
  callback: (time: JulianDate) => void;
}

const periodic = new WeakMap<Viewer["clock"], PeriodicCallbacks>();

/** Each trajectory refreshes once a quarter orbit. One clock listener can skip most ticks for the whole catalog. */
class PeriodicCallbacks {
  readonly #entries = new Set<PeriodicCallback>();
  readonly #remove: () => void;
  #checkedAt: JulianDate;
  /** Simulation seconds from the last check until any callback could fire, in either direction. */
  #remaining = 0;

  constructor(clock: Viewer["clock"]) {
    this.#checkedAt = clock.currentTime;
    const unsubscribe = clock.onTick.addEventListener(() => this.#tick(clock.currentTime));
    this.#remove = () => {
      unsubscribe();
      periodic.delete(clock);
    };
  }

  add(entry: PeriodicCallback): () => void {
    this.#entries.add(entry);
    this.#remaining = 0;
    return () => {
      if (this.#entries.delete(entry) && this.#entries.size === 0) {
        this.#remove();
      }
    };
  }

  #tick(time: JulianDate): void {
    // Check a microsecond early to allow for rounding when subtracting two time differences.
    if (Math.abs(JulianDate.secondsDifference(time, this.#checkedAt)) < this.#remaining - 1e-6) {
      return;
    }
    this.#checkedAt = time;
    this.#remaining = Infinity;
    for (const entry of this.#entries) {
      const elapsed = Math.abs(JulianDate.secondsDifference(time, entry.lastUpdated));
      if (elapsed < entry.interval) {
        this.#remaining = Math.min(this.#remaining, entry.interval - elapsed);
      } else {
        entry.lastUpdated = time;
        this.#remaining = Math.min(this.#remaining, entry.interval);
        entry.callback(time);
      }
    }
  }
}

export const CesiumCallbackHelper = {
  /** Fires on the tick after every `refreshRate` ticks. Returns the unsubscribe. */
  createPeriodicTickCallback(viewer: Viewer, refreshRate: number, callback: (time: JulianDate) => void): () => void {
    let ticks = 0;
    return viewer.clock.onTick.addEventListener(() => {
      if (ticks < refreshRate) {
        ticks += 1;
        return;
      }
      callback(viewer.clock.currentTime);
      ticks = 0;
    });
  },

  /**
   * Fire every `refreshRate` seconds of *simulation* time, so a faster clock
   * fires it more often in real time. Returns the unsubscribe.
   */
  createPeriodicTimeCallback(viewer: Viewer, refreshRate: number, callback: (time: JulianDate) => void): () => void {
    const { clock } = viewer;
    let callbacks = periodic.get(clock);
    if (!callbacks) {
      callbacks = new PeriodicCallbacks(clock);
      periodic.set(clock, callbacks);
    }
    return callbacks.add({ lastUpdated: clock.currentTime, interval: refreshRate, callback });
  },

  /**
   * Fires once `refreshRate` seconds have passed in both *simulation* and real time,
   * so a fast clock fires at most once per `refreshRate` real seconds and a paused one
   * never. Returns the unsubscribe.
   */
  createThrottledTimeCallback(viewer: Viewer, refreshRate: number, callback: (time: JulianDate) => void): () => void {
    let lastUpdated = viewer.clock.currentTime;
    let lastUpdatedMs = performance.now();
    return viewer.clock.onTick.addEventListener(() => {
      const time = viewer.clock.currentTime;
      const nowMs = performance.now();
      if (Math.abs(JulianDate.secondsDifference(time, lastUpdated)) < refreshRate || nowMs - lastUpdatedMs < refreshRate * 1000) {
        return;
      }
      callback(time);
      lastUpdated = time;
      lastUpdatedMs = nowMs;
    });
  },
};
