// The catalog sheet's state, at module scope so it survives the sheet's v-if remounts, and its
// actions on the globe, which go through setActivation like every activation writer.

import { storeToRefs } from "pinia";
import { computed, reactive, ref } from "vue";

import {
  type ApsisBox,
  type CatalogFilter,
  type CatalogRow,
  type CrossingDirection,
  catalogRows,
  crossfilter,
  FACET_BY_KEY,
  FACETS,
  IMAGERY_LEVELS,
  type FacetKey,
  type FilterChip,
  filterChips,
  leavesByParent,
  orbitLeafOf,
  type ShapeBox,
} from "@/modules/catalogFacets";
import { hideFromActivation } from "@/modules/satelliteActivation";
import type { SatelliteCatalog } from "@/modules/SatelliteCatalog";
import { useSatStore } from "@/stores/sat";

import { useSatelliteBrowser } from "./useSatelliteBrowser";

/** The most names one show writes to `sats=`, which every bookmark copies (ADR 0012). */
export const SHOW_CAP = 500;

/** The list's sort keys. */
export type SortKey = "name" | "satnum" | "orbit" | "country" | "launchDate" | "altitudeKm" | "inclinationDeg" | "imagery";

/** Picked values per facet. */
const pickedFacets = reactive(Object.fromEntries(FACETS.map((def) => [def.key, new Set<string>()])) as Record<FacetKey, Set<string>>);
/** Inclusive launch years, brushed on the histogram. */
const launchYears = ref<[number, number] | null>(null);
/** The box dragged on the orbit-shape plot. */
const shape = ref<ShapeBox | null>(null);
/** The box dragged on the apogee-perigee plot. */
const apsides = ref<ApsisBox | null>(null);
/** Hours of a sun-sync crossing, brushed on its chart, from inclusive to exclusive. */
const crossingHours = ref<[number, number] | null>(null);
/** The crossing direction picked in the chart's legend. */
const crossingDirection = ref<CrossingDirection | null>(null);
/** Name or NORAD id. */
const query = ref("");
/** Lists only what the globe shows. */
const activeOnly = ref(false);
/** The list's sort, by name at first. */
const sortKey = ref<SortKey>("name");
const sortDescending = ref(false);

/** A histogram's scale. */
export type HistogramScale = "linear" | "sqrt" | "log";
/** Square root, so the Starlink years do not flatten the rest. */
const launchScale = ref<HistogramScale>("sqrt");
/** Linear: no bin vanishes, and the directions compare across bars (ADR 0012). */
const crossingScale = ref<HistogramScale>("linear");
/** The crossing chart's hours: the daylit crossing alone, 06:00-18:00, or both of a satellite's in the 24-hour view. */
export type CrossingView = "daylit" | "fullDay";
/** The daylit crossing at first, where the Flocks image (ADR 0012). */
const crossingView = ref<CrossingView>("daylit");

/** The orbit facet's order, for sorting the list by orbit. */
const orbitRank = (row: CatalogRow): number => FACET_BY_KEY.orbit.order!.indexOf(orbitLeafOf(row.orbitClass, row.orbitKind));

/**
 * Names with their numbers in order. `localeCompare` with options builds a collator per
 * call: sorting 16,000 names took 358 ms that way and 28 ms with this one.
 */
const NUMERIC_ORDER = new Intl.Collator(undefined, { numeric: true });

/** A row's value for a sort key; undefined sorts last. */
function sortValue(row: CatalogRow, key: SortKey): string | number | undefined {
  if (key === "orbit") return orbitRank(row);
  if (key === "imagery") return row.imagery === undefined ? undefined : IMAGERY_LEVELS[row.imagery].rank;
  return row[key];
}

/** A sort value: undefined sorts last either way. */
type SortValue = string | number | undefined;

/** Undefined last, numbers by value, text by NUMERIC_ORDER. */
function compareSortValues(a: SortValue, b: SortValue): number {
  if (a === b) return 0;
  if (a === undefined) return 1;
  if (b === undefined) return -1;
  return typeof a === "number" && typeof b === "number" ? a - b : NUMERIC_ORDER.compare(String(a), String(b));
}

/**
 * Each row's place by `valueOf`, ties sharing one, Infinity where it has no value. Ranked
 * when the rows or the key change, so the matches, which change by the keystroke, sort by
 * number: collating 16,000 names took 32 ms, sorting them by place 6 ms.
 */
export function rankRows<T>(rows: readonly T[], valueOf: (row: T) => SortValue): Map<T, number> {
  const valued = rows.map((row) => ({ row, value: valueOf(row) }));
  valued.sort((a, b) => compareSortValues(a.value, b.value));
  const ranked = new Map<T, number>();
  let rank = 0;
  valued.forEach(({ row, value }, i) => {
    if (value === undefined) {
      rank = Infinity;
    } else if (i > 0 && compareSortValues(value, valued[i - 1]!.value) !== 0) {
      rank = i;
    }
    ranked.set(row, rank);
  });
  return ranked;
}

/** `rows`, every one ranked by `rankRows`, in rank order, or its reverse with the unranked still last. */
export function sortByRank<T>(rows: readonly T[], ranked: ReadonlyMap<T, number>, descending: boolean): T[] {
  const direction = descending ? -1 : 1;
  return rows.toSorted((a, b) => {
    const ar = ranked.get(a)!;
    const br = ranked.get(b)!;
    if (ar === br) return 0;
    if (ar === Infinity) return 1;
    if (br === Infinity) return -1;
    return (ar - br) * direction;
  });
}

/** The catalog sheet's filters, matches and globe actions. */
export function useCatalogFilters(catalog: SatelliteCatalog) {
  const satStore = useSatStore();
  const { catalogRevision, enabledSatellites } = storeToRefs(satStore);
  const browser = useSatelliteBrowser(catalog);

  const rows = computed<CatalogRow[]>(() => {
    void catalogRevision.value;
    return catalogRows(catalog.entries, browser.searchOnlyTags.value, Date.now());
  });

  const filter = computed<CatalogFilter>(() => ({
    facets: pickedFacets,
    launchYears: launchYears.value,
    shape: shape.value,
    apsides: apsides.value,
    crossingHours: crossingHours.value,
    crossingDirection: crossingDirection.value,
    query: query.value,
    activeOnly: activeOnly.value,
  }));

  const result = computed(() => crossfilter(rows.value, filter.value, browser.activeSatNames.value));

  const ranks = computed(() => rankRows(rows.value, (row) => sortValue(row, sortKey.value)));

  const matched = computed<CatalogRow[]>(() => sortByRank(result.value.matched, ranks.value, sortDescending.value));

  /** Each tree facet's leaves across the whole catalog, by parent. */
  const treeLeaves = computed(
    () => Object.fromEntries(FACETS.filter((def) => def.parentOf).map((def) => [def.key, leavesByParent(def, rows.value)])) as Partial<Record<FacetKey, Map<string, Set<string>>>>,
  );
  const chips = computed<FilterChip[]>(() => filterChips(filter.value, treeLeaves.value));

  function toggle(facet: FacetKey, value: string): void {
    const picked = pickedFacets[facet];
    if (picked.has(value)) {
      picked.delete(value);
    } else {
      picked.add(value);
    }
  }

  /** Picks all of `values`, or drops them when all are picked already. */
  function toggleAll(facet: FacetKey, values: readonly string[]): void {
    const picked = pickedFacets[facet];
    const all = values.every((value) => picked.has(value));
    for (const value of values) {
      if (all) {
        picked.delete(value);
      } else {
        picked.add(value);
      }
    }
  }

  /** A tree parent: every leaf it has across the catalog, not only those other filters leave visible. */
  function toggleParent(facet: FacetKey, parent: string): void {
    toggleAll(facet, [...(treeLeaves.value[facet]?.get(parent) ?? [])]);
  }

  function clearFacet(facet: FacetKey): void {
    pickedFacets[facet].clear();
  }

  function removeChip(chip: FilterChip): void {
    const { clears } = chip;
    if (clears === "launch") launchYears.value = null;
    else if (clears === "shape") shape.value = null;
    else if (clears === "apsides") apsides.value = null;
    else if (clears === "crossing") clearCrossing();
    else if (clears === "query") query.value = "";
    else if (clears === "activeOnly") activeOnly.value = false;
    else clears.values.forEach((value) => pickedFacets[clears.facet].delete(value));
  }

  function clearCrossing(): void {
    crossingHours.value = null;
    crossingDirection.value = null;
  }

  function clearFilters(): void {
    FACETS.forEach((def) => pickedFacets[def.key].clear());
    launchYears.value = null;
    shape.value = null;
    apsides.value = null;
    clearCrossing();
    query.value = "";
    activeOnly.value = false;
  }

  /** A second click on the same key reverses the order. */
  function sortBy(key: SortKey): void {
    if (sortKey.value === key) {
      sortDescending.value = !sortDescending.value;
    } else {
      sortKey.value = key;
      sortDescending.value = false;
    }
  }

  /** Replaces what the globe shows with the first SHOW_CAP matches. */
  function showOnly(matches: readonly CatalogRow[]): void {
    const names = matches.slice(0, SHOW_CAP).map((row) => row.name);
    satStore.setActivation({ enabledTags: [], enabledSatellites: names, disabledSatellites: [] });
  }

  /** Adds the first SHOW_CAP matches the globe does not show yet. */
  function add(matches: readonly CatalogRow[]): void {
    const names = matches
      .filter((row) => !browser.activeSatNames.value.has(row.name))
      .slice(0, SHOW_CAP)
      .map((row) => row.name);
    satStore.setActivation({ enabledSatellites: [...enabledSatellites.value, ...names] });
  }

  function hide(matches: readonly CatalogRow[]): void {
    satStore.setActivation(hideFromActivation(satStore, new Set(matches.map((row) => row.name)), catalog));
  }

  return {
    pickedFacets,
    launchYears,
    shape,
    apsides,
    crossingHours,
    crossingDirection,
    crossingView,
    query,
    activeOnly,
    sortKey,
    sortDescending,
    launchScale,
    crossingScale,
    /** The full catalog is loading. */
    isLoading: browser.loadingAll,
    loadAll: browser.loadAll,
    rows,
    /** Per-facet counts, launches per year, the plots' bright rows, daylit crossings per bin. */
    result,
    /** The matches, sorted. */
    matched,
    chips,
    /** What the globe shows, by name. */
    active: browser.activeSatNames,
    toggle,
    toggleAll,
    toggleParent,
    clearFacet,
    removeChip,
    clearFilters,
    sortBy,
    showOnly,
    add,
    hide,
    clearGlobe: browser.clearAll,
    toggleSat: browser.toggleSat,
    /** Never turns a satellite off: opening its info needs it built. */
  };
}
