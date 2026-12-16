// Where a satellite's passes come from; shaped like sampleSource. No inline fallback
// for a dead worker: 40 s of prediction on the main thread is worse than an empty table.

import type { SwathExtents } from "@/config/satelliteMetadata";

import type { GpRecord } from "./gp";
import { runPassCommand, type PassCommand, type PassRequest, type PassResponse, type PassStation, type WorkerPass } from "./passWorker";
import { poolSize } from "./sampleSource";
import { addWorkerTime } from "./workerTime";

export type { PassStation, WorkerPass };

export interface PassQuery {
  mode: string;
  stations: PassStation[];
  startEpochMs: number;
  endEpochMs: number;
  swath: SwathExtents;
}

export interface PassPredictorSource {
  passes(query: PassQuery): Promise<WorkerPass[] | undefined>;
}

export interface PassSource {
  /** `name` is the satellite's, which its passes carry. */
  predictorFor(name: string, record: GpRecord): PassPredictorSource;
}

/** Eight commands is about 64 ms a reply, so a station's table fills in progressively. */
const MAX_COMMANDS_PER_MESSAGE = 8;

/** Predicts on the calling thread, for tests. */
export class InlinePassSource implements PassSource {
  predictorFor(name: string, record: GpRecord): PassPredictorSource {
    return {
      passes: (query) => {
        const reply = runPassCommand({ kind: "passes", name, record, ...query });
        return Promise.resolve(reply.kind === "passes" ? reply.passes : undefined);
      },
    };
  }
}

interface Pending {
  resolve: (passes: WorkerPass[] | undefined) => void;
  command: PassCommand;
}

/**
 * A pool, as the sampler's: predicting is pure, so any worker takes any batch. One worker
 * took 10 s for a station's passes over 3,000 satellites, nearly 3.4 ms each.
 */
export class WorkerPassSource implements PassSource {
  #workers: Worker[] = [];

  /** The worker the next batch goes to. */
  #nextWorker = 0;

  #broken = false;

  #nextBatchId = 1;

  #queued: Pending[] = [];

  #flushScheduled = false;

  #inFlight = new Map<number, Pending[]>();

  predictorFor(name: string, record: GpRecord): PassPredictorSource {
    return {
      passes: (query) => {
        if (this.#broken) {
          return Promise.resolve(undefined);
        }
        return new Promise<WorkerPass[] | undefined>((resolve) => {
          this.#queued.push({ resolve, command: { kind: "passes", name, record, ...query } });
          this.#schedule();
        });
      },
    };
  }

  /**
   * No deadline timer, unlike sampleSource: a batch can take a second, and nothing beats waiting.
   */
  #schedule(): void {
    if (this.#flushScheduled) {
      return;
    }
    this.#flushScheduled = true;
    queueMicrotask(() => {
      this.#flushScheduled = false;
      this.#flush();
    });
  }

  /** Started by the first prediction, which needs a ground station: until then the pool would sit idle, each worker holding satellite.js. */
  #start(): void {
    if (typeof Worker !== "function") {
      this.#giveUp("this environment has no Worker");
      return;
    }
    try {
      for (let index = 0; index < poolSize(); index += 1) {
        const worker = new Worker(new URL("./passWorker.ts", import.meta.url), { type: "module" });
        worker.addEventListener("message", (event: MessageEvent<PassResponse>) => {
          addWorkerTime(event.data.workMs);
          this.#accept(event.data);
        });
        worker.addEventListener("error", (event) => this.#giveUp(event.message || "worker error"));
        this.#workers.push(worker);
      }
    } catch (error) {
      this.#giveUp(error instanceof Error ? error.message : String(error));
    }
  }

  #flush(): void {
    if (this.#workers.length === 0 && !this.#broken) {
      this.#start();
    }
    const queued = this.#queued;
    this.#queued = [];
    if (queued.length === 0 || this.#workers.length === 0) {
      return;
    }
    for (let offset = 0; offset < queued.length; offset += MAX_COMMANDS_PER_MESSAGE) {
      const pending = queued.slice(offset, offset + MAX_COMMANDS_PER_MESSAGE);
      const batchId = this.#nextBatchId++;
      const commands = pending.map((item) => item.command);
      this.#inFlight.set(batchId, pending);
      const worker = this.#workers[this.#nextWorker]!;
      this.#nextWorker = (this.#nextWorker + 1) % this.#workers.length;
      // A transfer list, not a target origin — see sampleSource.
      // eslint-disable-next-line unicorn/require-post-message-target-origin
      worker.postMessage({ batchId, commands } satisfies PassRequest);
    }
  }

  #accept(response: PassResponse): void {
    const pending = this.#inFlight.get(response.batchId);
    if (!pending) {
      return;
    }
    this.#inFlight.delete(response.batchId);
    response.replies.forEach((reply, index) => {
      pending[index]?.resolve(reply.kind === "passes" ? reply.passes : undefined);
    });
  }

  /** Loud, and once: a dead worker otherwise looks like a station with nothing overhead. */
  #giveUp(reason: string): void {
    if (this.#broken) {
      return;
    }
    this.#broken = true;
    console.error(`Pass prediction worker unavailable (${reason}); pass tables will stay empty`);
    this.#workers.forEach((worker) => worker.terminate());
    this.#workers = [];
    for (const pending of this.#inFlight.values()) {
      for (const item of pending) {
        item.resolve(undefined);
      }
    }
    this.#inFlight.clear();
    const queued = this.#queued;
    this.#queued = [];
    for (const item of queued) {
      item.resolve(undefined);
    }
  }
}
