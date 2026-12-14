// The tables the satellite table is built from (ADR 0006, 0008, 0018): SATCAT, GCAT's
// catalog, organisations and payloads, and CEOS's lists as one file. Each is stored as the
// file upstream served, or the one its spec put together, gzip-compressed, with its parsed
// rows and a status beside it. Two paths store them,
// PUT /api/upstream/<name> (push-catalog) and the Worker's own fetch; every GP update
// reads the rows. None is a group source: a missing table costs enrichment and fails no group.

import { download, type FetchImpl } from "./download.ts";
import { type GroupStore, upstreamStatuses } from "./store.ts";
import type { UpstreamName, UpstreamStatus } from "./types.ts";

/** One downloaded table: where it lives and how its file becomes rows. */
export interface UpstreamSpec<T> {
  /** Its KV keys, its entry in /api/status, and its path in PUT /api/upstream/<name>. */
  name: UpstreamName;
  /** Where upstream serves the whole table; the first download of an assembled one. */
  url: string;
  /**
   * For a table that is several downloads, in place of one conditional GET of `url`: puts
   * its file together through `get`, which answers a URL's body and throws unless it is a
   * 200. Answers undefined while `etag`, the stored file's, is still current.
   */
  assemble?: (get: (url: string) => Promise<string>, etag: string | undefined) => Promise<{ body: string; etag?: string } | undefined>;
  /** Throws on a body that is not this table, which then is not stored. */
  parse(body: string): T;
  /** For one download alone. */
  timeoutMs: number;
  /** After this long without a check, /api/status marks the table stale. */
  staleAfterMs: number;
}

/**
 * A parse that keeps fewer than this share of the stored rows is refused. The parsers
 * catch a cut row, not a file cut at a line break; neither table ever halves.
 */
const MIN_ROW_RATIO = 0.5;

/** Exactly one of `body`, `notModified` and `error` is set. */
export interface UpstreamFetch {
  /** Upstream's HTTP status; absent when the request itself failed. */
  status?: number;
  /** How long the download took. */
  ms: number;
  /** The file as served, on a 200. */
  body?: string;
  /** The ETag served with `body`, to send as If-None-Match next time; an assembled table's version. */
  etag?: string;
  /** The stored file is current: upstream answered 304, or an assembled table's version stands. */
  notModified?: boolean;
  /** Why the download failed. */
  error?: string;
}

/** A table that is several downloads, put together by its spec. */
async function assembleUpstream(
  fetchImpl: FetchImpl,
  spec: UpstreamSpec<unknown>,
  assemble: NonNullable<UpstreamSpec<unknown>["assemble"]>,
  etag?: string,
): Promise<UpstreamFetch> {
  const started = Date.now();
  const get = async (url: string): Promise<string> => {
    const { value, error } = await download(fetchImpl, url, { timeoutMs: spec.timeoutMs }, async (res) => {
      if (res.status !== 200) {
        throw new Error(`HTTP ${res.status} for ${url}`);
      }
      return res.text();
    });
    if (value === undefined) {
      throw new Error(error);
    }
    return value;
  };
  try {
    const file = await assemble(get, etag);
    return { ms: Date.now() - started, status: 200, ...(file ?? { notModified: true }) };
  } catch (err) {
    return { ms: Date.now() - started, error: err instanceof Error ? err.message : String(err) };
  }
}

/**
 * Never throws. Conditional on `etag`, the stored file's, so an unchanged table costs a
 * 304, or an assembled table the request for its version.
 */
export async function fetchUpstream(fetchImpl: FetchImpl, spec: UpstreamSpec<unknown>, etag?: string): Promise<UpstreamFetch> {
  if (spec.assemble !== undefined) {
    return assembleUpstream(fetchImpl, spec, spec.assemble, etag);
  }
  const headers = etag === undefined ? undefined : { "If-None-Match": etag };
  const { ms, value, error } = await download(fetchImpl, spec.url, { timeoutMs: spec.timeoutMs, headers }, async (res): Promise<Omit<UpstreamFetch, "ms">> => {
    if (res.status === 200) {
      return { status: 200, body: await res.text(), etag: res.headers?.get("ETag") ?? undefined };
    }
    return res.status === 304 ? { status: 304, notModified: true } : { status: res.status, error: `HTTP ${res.status}` };
  });
  return value === undefined ? { ms, error } : { ms, ...value };
}

/** GCAT's catalog is 18.4 MiB against KV's 25 MiB value limit; gzip makes it 2.6 MiB. */
async function gzip(blob: Blob): Promise<Uint8Array> {
  return new Uint8Array(await new Response(blob.stream().pipeThrough(new CompressionStream("gzip"))).arrayBuffer());
}

/** The stored file back as the text upstream served. */
async function gunzip(bytes: Uint8Array): Promise<string> {
  // A copy, typed as backed by an ArrayBuffer, which Blob needs.
  return new Response(new Blob([new Uint8Array(bytes)]).stream().pipeThrough(new DecompressionStream("gzip"))).text();
}

function checkedRowCount(parsed: unknown, stored: number | undefined): number {
  const count = Object.keys(parsed as object).length;
  if (stored !== undefined && count < stored * MIN_ROW_RATIO) {
    throw new Error(`${count} rows, against ${stored} stored: cut off?`);
  }
  return count;
}

/**
 * Parses `body` first, and stores it only if that succeeds: an error page or a cut-off
 * download never replaces a good file. A refused file is recorded as the status's error.
 */
export async function storeUpstream<T>(
  spec: UpstreamSpec<T>,
  store: GroupStore,
  body: string,
  etag: string | undefined,
  now: string,
): Promise<{ stored: boolean; status: UpstreamStatus }> {
  let parsed: T;
  let rows: number;
  try {
    parsed = spec.parse(body);
    const stored = (await store.listUpstreams()).has(spec.name) ? (await store.readStatus(spec.name))?.rows : undefined;
    rows = checkedRowCount(parsed, stored);
  } catch (err) {
    const message = `refused: ${err instanceof Error ? err.message : String(err)}`;
    console.warn(`upstream ${spec.name}: ${message} (keeping the stored file)`);
    return { stored: false, status: await recordFailure(spec.name, store, message, now) };
  }
  const blob = new Blob([body]);
  await store.writeUpstream(spec.name, await gzip(blob));
  await store.writeUpstreamRows(spec.name, parsed);
  const status: UpstreamStatus = { updated: now, checked: now, etag, bytes: blob.size, rows };
  await store.writeStatus(spec.name, status);
  console.log(`upstream ${spec.name}: stored ${status.rows} rows, ${status.bytes} bytes`);
  return { stored: true, status };
}

/**
 * Upstream answered 304, or with the version an assembled table is stored under: it
 * still serves the file stored here, so the check is recorded and an earlier error is
 * resolved. The rows are parsed from the stored file again, so a parser change reaches
 * them at the next check; a file the parser now rejects keeps its old rows and records
 * the error.
 */
export async function recordUnchanged<T>(spec: UpstreamSpec<T>, store: GroupStore, now: string): Promise<UpstreamStatus> {
  const { lastError: _resolved, lastErrorAt: _resolvedAt, ...previous } = (await store.readStatus(spec.name)) ?? {};
  const status: UpstreamStatus = { ...previous, checked: now };
  let parsed: T;
  try {
    const bytes = await store.readUpstream(spec.name);
    if (!bytes) throw new Error("file missing");
    parsed = spec.parse(await gunzip(bytes));
    status.rows = checkedRowCount(parsed, previous.rows);
  } catch (err) {
    const message = `stored file unreadable: ${err instanceof Error ? err.message : String(err)}`;
    console.warn(`upstream ${spec.name}: ${message} (keeping the stored rows)`);
    // Ask for a fresh file next time, even if upstream still serves this ETag.
    delete status.etag;
    status.lastError = message;
    status.lastErrorAt = now;
    await store.writeStatus(spec.name, status);
    return status;
  }
  await store.writeUpstreamRows(spec.name, parsed);
  await store.writeStatus(spec.name, status);
  return status;
}

/**
 * The download failed or the file was refused; the stored file stands. `checked`
 * stays, so a table that keeps failing goes stale.
 */
export async function recordFailure(name: UpstreamName, store: GroupStore, error: string, now: string): Promise<UpstreamStatus> {
  const status: UpstreamStatus = { ...(await store.readStatus(name)), lastError: error, lastErrorAt: now };
  await store.writeStatus(name, status);
  return status;
}

/** The stored file's ETag, for a conditional download; none without the file (store.ts, upstreamStatuses). */
export async function storedEtag(name: UpstreamName, store: GroupStore): Promise<string | undefined> {
  return (await upstreamStatuses(store))[name]?.etag;
}

/**
 * The Worker's own fetch of one table, conditional on the stored file. A failed
 * download is recorded, not thrown; a failing store throws.
 */
export async function refreshUpstream<T>(spec: UpstreamSpec<T>, store: GroupStore, fetchImpl: FetchImpl, now: string): Promise<UpstreamStatus> {
  const result = await fetchUpstream(fetchImpl, spec, await storedEtag(spec.name, store));
  if (result.body !== undefined) {
    return (await storeUpstream(spec, store, result.body, result.etag, now)).status;
  }
  if (result.notModified) {
    console.log(`upstream ${spec.name}: unchanged (HTTP ${result.status}) in ${result.ms}ms`);
    return recordUnchanged(spec, store, now);
  }
  console.warn(`upstream ${spec.name}: FAILED after ${result.ms}ms — ${result.error}`);
  return recordFailure(spec.name, store, result.error ?? "fetch failed", now);
}

/**
 * The stored rows, not the file: parsing the files put a GP update over the
 * deployed Worker's 2 s CPU limit now and then (ADR 0008). Undefined when none are
 * stored: the GP update then enriches without this table.
 */
export async function loadUpstream<T>(spec: UpstreamSpec<T>, store: GroupStore): Promise<T | undefined> {
  const rows = await store.readUpstreamRows(spec.name);
  if (rows === undefined) {
    console.warn(`gp refresh: no stored ${spec.name}; enriching without it`);
  }
  return rows as T | undefined;
}
