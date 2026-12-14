// Store-agnostic: the Worker runs it against KV (api.ts), scripts/update-static-gp.mjs against disk.

import { CEOS } from "./ceos.ts";
import type { FetchImpl } from "./download.ts";
import { evaluateGroups } from "./evaluate.ts";
import { buildStatuses, withConfig } from "./groupsIndex.ts";
import { SatelliteTable } from "./satelliteTable.ts";
import { collectSources, fetchSources, type SourceInput, type SourceProbe, toProbe, toRecordsBySource } from "./sources.ts";
import type { GroupStore } from "./store.ts";
import type { GroupsConfig, GroupsIndex, UpstreamName, UpstreamStatus } from "./types.ts";
import { refreshUpstream } from "./upstream.ts";
import { UPSTREAMS } from "./upstreams.ts";

export interface RefreshReport {
  index: GroupsIndex;
  sources: SourceProbe[];
  written: number;
  skipped: number;
  durationMs: number;
}

/** Failed groups get no write, so their last-known-good value stays in the store. */
export async function refreshGroups(config: GroupsConfig, store: GroupStore, input: SourceInput): Promise<RefreshReport> {
  const defs = config.groups;
  const startedMs = Date.now();
  const now = new Date().toISOString();
  console.log(`gp refresh: start — ${defs.length} groups, ${collectSources(defs).length} sources`);

  const fetched = await fetchSources(defs, input);
  const evaluated = evaluateGroups(defs, toRecordsBySource(fetched));
  const previous = await store.readIndex();
  const statuses = buildStatuses(defs, evaluated, previous, now);

  // The stored tables' rows, as last parsed from their files (ADR 0008).
  const table = await SatelliteTable.load(store, config);

  let written = 0;
  let skipped = 0;
  await Promise.all(
    defs.map((def) => {
      const result = evaluated.get(def.name);
      if (result === undefined || result instanceof Error) {
        skipped++;
        return undefined;
      }
      for (const warning of result.warnings) {
        console.warn(`gp refresh: ${def.name}: ${warning}`);
      }
      // After evaluateGroups, so every served record, includes and extras too, gets exactly one pass.
      const records = table.enrich(result.records);
      written++;
      return store.writeGroup(def.name, records, { updated: now, count: records.length });
    }),
  );

  // A failed group contributes no records, so its satellites would look unmatched:
  // check only when every group evaluated.
  if (skipped > 0) {
    console.log(`gp refresh: skipping the satellite-table check — ${skipped} group(s) failed, so unmatched entries cannot be distinguished from unreachable ones`);
  } else {
    for (const entry of table.unmatched()) {
      console.warn(`gp refresh: satellite table entry ${entry.noradId}${entry.name ? ` (${entry.name})` : ""} matched no record in any group`);
    }
  }

  // One line when CEOS gave nothing, which is a missing table and not a misspelling per satellite.
  const withoutInstrument = table.imageryWithoutInstrument;
  if (withoutInstrument.length > 0 && !table.rows[CEOS.name]) {
    console.warn(`gp refresh: no satellite has instruments from CEOS, so no app shows the imagery of ${new Set(withoutInstrument.map(({ noradId }) => noradId)).size} of them`);
  } else {
    for (const { noradId, instrument } of withoutInstrument) {
      console.warn(`gp refresh: imagery manifest: satellite ${noradId} has no instrument ${JSON.stringify(instrument)}, so no app shows its imagery`);
    }
  }

  const refreshed: GroupsIndex = { updated: now, groups: statuses };
  // The static snapshot is served straight from disk, so write the config's half too.
  const index = withConfig(refreshed, config);
  await store.writeIndex(index);
  const durationMs = Date.now() - startedMs;
  console.log(
    `gp refresh: done in ${durationMs}ms — ${written} groups written, ${skipped} skipped/failed, enriched from ${Object.entries(table.rows)
      .map(([name, rows]) => `${rows} ${name}`)
      .join(", ")} rows`,
  );
  return { index, sources: fetched.map(toProbe), written, skipped, durationMs };
}

/**
 * The Worker's own fetch of every upstream table, one after another, each conditional
 * on its stored file. The groups pick them up at the next GP update. A table whose
 * store write fails is reported with its error, and the next one is still fetched.
 */
export async function refreshUpstreams(store: GroupStore, fetchImpl: FetchImpl): Promise<Partial<Record<UpstreamName, UpstreamStatus>>> {
  const now = new Date().toISOString();
  const statuses: Partial<Record<UpstreamName, UpstreamStatus>> = {};
  for (const spec of UPSTREAMS) {
    try {
      // eslint-disable-next-line no-await-in-loop -- one file in memory at a time; GCAT's is 19 MB
      statuses[spec.name] = await refreshUpstream(spec, store, fetchImpl, now);
    } catch (err) {
      const message = err instanceof Error ? err.message : String(err);
      console.warn(`upstream ${spec.name}: store failed — ${message}`);
      statuses[spec.name] = { lastError: `store failed: ${message}`, lastErrorAt: now };
    }
  }
  return statuses;
}
