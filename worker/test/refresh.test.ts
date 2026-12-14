import { describe, expect, it, vi } from "vitest";

import { CEOS } from "../src/gp/ceos.ts";
import type { FetchImpl } from "../src/gp/download.ts";
import { GCAT_CATALOG, GCAT_ORGS, GCAT_PAYLOADS } from "../src/gp/gcat.ts";
import { refreshGroups, refreshUpstreams } from "../src/gp/refresh.ts";
import { SATCAT } from "../src/gp/satcat.ts";
import type { GroupsConfig, GroupsIndex, OmmRecord } from "../src/gp/types.ts";
import { storeUpstream } from "../src/gp/upstream.ts";
import { UPSTREAMS } from "../src/gp/upstreams.ts";
import { CEOS_ETAG, CEOS_MISSIONS, CEOS_VERSION, ceosAnswers, ceosFile } from "./ceosFixtures.ts";
import { GCAT_CATALOG_LINES, GCAT_ORGS_LINES, GCAT_PAYLOADS_LINES, gcatCatalog, gcatOrgs, gcatPayloads } from "./gcatFixtures.ts";
import { memoryStore } from "./memoryStore.ts";

const CONFIG: GroupsConfig = { groups: [{ name: "stations", sources: [{ celestrak: "stations" }] }] };

const SATCAT_HEADER =
  "OBJECT_NAME,OBJECT_ID,NORAD_CAT_ID,OBJECT_TYPE,OPS_STATUS_CODE,OWNER,LAUNCH_DATE,LAUNCH_SITE,DECAY_DATE,PERIOD,INCLINATION,APOGEE,PERIGEE,RCS,DATA_STATUS_CODE,ORBIT_CENTER,ORBIT_TYPE";

/**
 * Two rows in CelesTrak's real column order and CRLF line endings: ISS, and the
 * Nauka module docked to it.
 */
const SATCAT_CSV = [
  SATCAT_HEADER,
  "ISS (ZARYA),1998-067A,25544,PAY,+,ISS,1998-11-20,TYMSC,,92.94,51.63,424,414,399.0524,,EA,ORB",
  "ISS (NAUKA),2021-066A,49044,PAY,+,CIS,2021-07-21,TYMSC,,92.94,51.63,424,414,,,25544,DOC",
].join("\r\n");

const UPSTREAM_URLS = new Set(UPSTREAMS.map((spec) => spec.url));

/** A GP update reads the tables from the store; asking upstream for one fails the test. */
function okFetch(records: unknown[]): FetchImpl {
  return async (url) => {
    expect(UPSTREAM_URLS.has(url), `a GP update fetched ${url}`).toBe(false);
    return { status: 200, text: async () => JSON.stringify(records) };
  };
}

const failingFetch: FetchImpl = async () => ({ status: 500, text: async () => "upstream error" });

const NOW = "2026-10-07T00:00:00.000Z";

describe("refreshGroups", () => {
  it("writes evaluated groups and the rebuilt index through the store", async () => {
    const { store, groups, index } = memoryStore();
    const report = await refreshGroups(CONFIG, store, okFetch([{ OBJECT_NAME: "ISS (ZARYA)", NORAD_CAT_ID: 25544 }]));

    expect(report.written).toBe(1);
    expect(report.skipped).toBe(0);

    const written = groups.get("stations");
    expect(written).toBeDefined();
    expect(written!.records).toHaveLength(1);
    expect(written!.metadata.count).toBe(1);
    expect(written!.metadata.updated).toBe(report.index.updated);

    expect(index()).toEqual(report.index);
    expect(report.index.groups).toEqual([expect.objectContaining({ name: "stations", count: 1, updated: report.index.updated })]);
  });

  // The static snapshot is served straight from disk, so its index carries the config's half.
  it("writes the config's tags and presets into the index", async () => {
    const { store, index } = memoryStore();
    const config: GroupsConfig = {
      groups: [{ name: "stations", sources: [{ celestrak: "stations" }], tags: ["Stations"] }],
      presets: [{ name: "default", defaults: { tags: "Stations" }, groups: [{ name: "stations" }] }],
    };
    await refreshGroups(config, store, okFetch([{ OBJECT_NAME: "ISS (ZARYA)", NORAD_CAT_ID: 25544 }]));

    expect(index()!.groups[0]?.tags).toEqual(["Stations"]);
    expect(index()!.presets).toEqual({ default: { defaults: { tags: "Stations" }, groups: [{ name: "stations" }] } });
  });

  it("keeps last-known-good when a source fails: no write, index carries the old status", async () => {
    const previous: GroupsIndex = {
      updated: "2026-07-01T00:00:00.000Z",
      groups: [{ name: "stations", updated: "2026-07-01T00:00:00.000Z", count: 5 }],
    };
    const { store, groups, index } = memoryStore(previous);
    const report = await refreshGroups(CONFIG, store, failingFetch);

    expect(report.written).toBe(0);
    expect(report.skipped).toBe(1);
    expect(groups.size).toBe(0);

    const status = index()!.groups[0]!;
    expect(status.name).toBe("stations");
    expect(status.updated).toBe("2026-07-01T00:00:00.000Z");
    expect(status.count).toBe(5);
    expect(status.lastError).toBeTruthy();
  });

  it.each([null, {}, { NORAD_CAT_ID: "" }, { NORAD_CAT_ID: {} }, { NORAD_CAT_ID: 2, OBJECT_NAME: 42 }])("keeps the previous group when a later row is invalid: %j", async (row) => {
    const { store, groups } = memoryStore();
    await refreshGroups(CONFIG, store, okFetch([{ NORAD_CAT_ID: "25544" }]));
    const previous = groups.get("stations");
    const report = await refreshGroups(CONFIG, store, okFetch([{ NORAD_CAT_ID: 1 }, row]));

    expect(report.skipped).toBe(1);
    expect(report.sources[0]?.error).toMatch(/element 1/);
    expect(groups.get("stations")).toBe(previous);
  });

  it("attaches satellite-table metadata to the records it writes", async () => {
    const config: GroupsConfig = {
      ...CONFIG,
      satellites: [{ noradId: 25544, name: "ISS", metadata: { swathStarboardKm: 205, swathPortKm: 205 } }],
    };
    const { store, groups } = memoryStore();
    await refreshGroups(
      config,
      store,
      okFetch([
        { OBJECT_NAME: "ISS (ZARYA)", NORAD_CAT_ID: 25544 },
        { OBJECT_NAME: "CSS (TIANHE)", NORAD_CAT_ID: 48274 },
      ]),
    );

    const written = groups.get("stations")!.records as OmmRecord[];
    expect(written[0]!.metadata).toEqual({ swathStarboardKm: 205, swathPortKm: 205 });
    // The frontend defaults unlisted satellites.
    expect(written[1]).not.toHaveProperty("metadata");
  });

  it("warns about a table entry that matched no record, but not about a decayed one", async () => {
    const warn = vi.spyOn(console, "warn").mockImplementation(() => {});
    const config: GroupsConfig = {
      ...CONFIG,
      satellites: [
        { noradId: 99999, name: "GONE", metadata: { coneFovDeg: 12 } },
        { noradId: 51036, name: "FOREST-1", decayed: true, metadata: { coneFovDeg: 12 } },
      ],
    };
    const { store } = memoryStore();
    await refreshGroups(config, store, okFetch([{ OBJECT_NAME: "ISS (ZARYA)", NORAD_CAT_ID: 25544 }]));

    const messages = warn.mock.calls.map((call) => String(call[0]));
    expect(messages.some((m) => m.includes("99999") && m.includes("matched no record in any group"))).toBe(true);
    expect(messages.some((m) => m.includes("51036"))).toBe(false);
    warn.mockRestore();
  });
});

const imagery = (instrument: string) => [{ instrument, provider: "gibs", layer: "a", label: "A", kind: "rgb" }];

describe("refreshGroups + imagery", () => {
  const RECORDS = [{ OBJECT_NAME: "ISS (ZARYA)", NORAD_CAT_ID: 25544 }];

  it("warns about the imagery of an instrument CEOS does not give the satellite", async () => {
    const warn = vi.spyOn(console, "warn").mockImplementation(() => {});
    const config: GroupsConfig = { ...CONFIG, satellites: [{ noradId: 25544, metadata: { imagery: [...imagery("PHyTIR"), ...imagery("HICO")] } }] };
    const { store, groups } = memoryStore();
    await storeAll(store);
    await refreshGroups(config, store, okFetch(RECORDS));

    expect((groups.get("stations")!.records as OmmRecord[])[0]!.metadata).toMatchObject({ imagery: [...imagery("PHyTIR"), ...imagery("HICO")] });
    const messages = warn.mock.calls.map((call) => String(call[0]));
    expect(messages.filter((m) => m.includes("imagery"))).toEqual(['gp refresh: imagery manifest: satellite 25544 has no instrument "HICO", so no app shows its imagery']);
    warn.mockRestore();
  });

  it("says so once when no CEOS table is stored", async () => {
    const warn = vi.spyOn(console, "warn").mockImplementation(() => {});
    const config: GroupsConfig = {
      ...CONFIG,
      satellites: [
        { noradId: 25544, metadata: { imagery: imagery("PHyTIR") } },
        { noradId: 25994, decayed: true, metadata: { imagery: imagery("MODIS") } },
      ],
    };
    const { store, groups } = memoryStore();
    await refreshGroups(config, store, okFetch(RECORDS));

    expect((groups.get("stations")!.records as OmmRecord[])[0]!.metadata).toEqual({ imagery: imagery("PHyTIR") });
    const messages = warn.mock.calls.map((call) => String(call[0]));
    expect(messages.filter((m) => m.includes("imagery"))).toEqual(["gp refresh: no satellite has instruments from CEOS, so no app shows the imagery of 2 of them"]);
    warn.mockRestore();
  });
});

/** Stores every table from the fixtures, as push-catalog would. */
async function storeAll(store: Parameters<typeof storeUpstream>[1]): Promise<void> {
  await storeUpstream(SATCAT, store, SATCAT_CSV, undefined, NOW);
  await storeUpstream(GCAT_CATALOG, store, gcatCatalog(GCAT_CATALOG_LINES.ISS, GCAT_CATALOG_LINES.NAUKA), undefined, NOW);
  await storeUpstream(GCAT_ORGS, store, gcatOrgs(...Object.values(GCAT_ORGS_LINES)), undefined, NOW);
  await storeUpstream(GCAT_PAYLOADS, store, gcatPayloads(GCAT_PAYLOADS_LINES.ISS), undefined, NOW);
  await storeUpstream(CEOS, store, ceosFile({ missions: [CEOS_MISSIONS.ECOSTRESS, CEOS_MISSIONS.BLACKSKY] }), undefined, NOW);
}

// What a GP update reads from the stored tables; upstream.test.ts covers storing them.
describe("refreshGroups + stored tables", () => {
  const RECORDS = [
    { OBJECT_NAME: "ISS (ZARYA)", NORAD_CAT_ID: 25544 },
    { OBJECT_NAME: "ISS (NAUKA)", NORAD_CAT_ID: 49044 },
  ];

  it("joins every stored table into one bag per satellite, codes named", async () => {
    const { store, groups } = memoryStore();
    await storeAll(store);
    await refreshGroups(CONFIG, store, okFetch(RECORDS));

    const [iss, nauka] = groups.get("stations")!.records as OmmRecord[];
    expect(iss!.metadata).toEqual({
      launchDate: "1998-11-20",
      launchSite: "TYMSC",
      opsStatus: "+",
      orbitType: "ORB",
      orbitCenter: "EA",
      country: "USA",
      bus: "77KS",
      manufacturer: "KHRR",
      operator: "JSC",
      massKg: 20281,
      lengthM: 12.6,
      diameterM: 4.2,
      spanM: 23.9,
      shape: "Cyl + 2 Pan",
      opOrbit: "LLEO/I",
      estimated: ["diameterM"],
      category: "SS",
      class: "C",
      program: "TsM",
      instruments: [{ name: "PHyTIR", fullName: "Prototype HyspIRI Thermal Infrared Radiometer (PHyTIR)", kind: "High-resolution nadir-scanning IR spectrometer", bands: ["TIR"] }],
    });
    // Nauka is docked, and SATCAT is the only thing that knows it.
    expect(nauka!.metadata).toMatchObject({ orbitType: "DOC", orbitCenter: "25544", country: "Russia", operator: "RKK Energiya" });
  });

  it("enriches from whichever tables are stored, and fails no group for a missing one", async () => {
    const { store, groups } = memoryStore();
    await storeUpstream(GCAT_CATALOG, store, gcatCatalog(GCAT_CATALOG_LINES.ISS), undefined, NOW);
    const report = await refreshGroups(CONFIG, store, okFetch(RECORDS));

    expect(report.written).toBe(1);
    // No organisations table, so the codes stay codes; no SATCAT, so no launch.
    expect((groups.get("stations")!.records as OmmRecord[])[0]!.metadata).toMatchObject({ country: "US", operator: "JSC" });
    expect((groups.get("stations")!.records as OmmRecord[])[0]!.metadata).not.toHaveProperty("launchDate");
  });

  it("enriches nothing rather than failing when no table is stored", async () => {
    const { store, groups } = memoryStore();
    const report = await refreshGroups(CONFIG, store, okFetch(RECORDS));

    expect(report.written).toBe(1);
    expect(groups.get("stations")!.records[0]).not.toHaveProperty("metadata");
  });

  it("lets a curated field win over a table's without erasing the rest of the row", async () => {
    const config: GroupsConfig = {
      ...CONFIG,
      satellites: [{ noradId: 25544, name: "ISS", metadata: { operator: "NASA and Roscosmos", swathStarboardKm: 205, swathPortKm: 205 } }],
    };
    const { store, groups } = memoryStore();
    await storeAll(store);
    await refreshGroups(config, store, okFetch(RECORDS));

    expect((groups.get("stations")!.records as OmmRecord[])[0]!.metadata).toMatchObject({
      operator: "NASA and Roscosmos",
      swathStarboardKm: 205,
      country: "USA",
      launchDate: "1998-11-20",
    });
  });
});

// ADR 0007: a constellation's model by its GCAT bus, a listed NORAD id first.
describe("refreshGroups + model buses", () => {
  const RECORDS = [
    { OBJECT_NAME: "ISS (ZARYA)", NORAD_CAT_ID: 25544 },
    { OBJECT_NAME: "ISS (NAUKA)", NORAD_CAT_ID: 49044 },
  ];

  it("gives a satellite of a listed bus that bus's model, and a listed NORAD id wins", async () => {
    const config: GroupsConfig = {
      ...CONFIG,
      // The ISS is a 77KS, Nauka an Almaz; a manifest lists Nauka by NORAD id.
      modelBuses: { "77KS": "BUS-77KS.glb", Almaz: "BUS-ALMAZ.glb" },
      satellites: [{ noradId: 49044, metadata: { modelFile: "NAUKA.glb" } }],
    };
    const { store, groups } = memoryStore();
    await storeAll(store);
    await refreshGroups(config, store, okFetch(RECORDS));

    const [iss, nauka] = groups.get("stations")!.records as OmmRecord[];
    expect(iss!.metadata).toMatchObject({ bus: "77KS", modelFile: "BUS-77KS.glb", model: { file: "BUS-77KS.glb" } });
    expect(nauka!.metadata).toMatchObject({ bus: "Almaz", modelFile: "NAUKA.glb", model: { file: "NAUKA.glb" } });
  });

  it("gives no model without a GCAT bus", async () => {
    const config: GroupsConfig = { ...CONFIG, modelBuses: { "77KS": "BUS-77KS.glb" } };
    const { store, groups } = memoryStore();
    // SATCAT only: no bus to match.
    await storeUpstream(SATCAT, store, SATCAT_CSV, undefined, NOW);
    await refreshGroups(config, store, okFetch(RECORDS));

    expect((groups.get("stations")!.records as OmmRecord[])[0]!.metadata).not.toHaveProperty("modelFile");
  });
});

describe("refreshUpstreams", () => {
  it("asks for every table, each conditional on its own stored file", async () => {
    const { store } = memoryStore();
    await storeUpstream(SATCAT, store, SATCAT_CSV, '"abc"', NOW);
    // CEOS's version is asked for, not sent: the stored one stands, so nothing else is.
    await storeUpstream(CEOS, store, ceosFile(), CEOS_ETAG, NOW);
    const asked = new Map<string, string | undefined>();
    const statuses = await refreshUpstreams(store, async (url, init) => {
      asked.set(url, init?.headers?.["If-None-Match"]);
      return url === CEOS.url ? { status: 200, text: async () => JSON.stringify(CEOS_VERSION) } : { status: 304, text: async () => "" };
    });

    expect([...asked.keys()]).toEqual(UPSTREAMS.map((spec) => spec.url));
    expect(asked.get(SATCAT.url)).toBe('"abc"');
    expect(asked.get(GCAT_CATALOG.url)).toBeUndefined();
    expect(Object.keys(statuses)).toEqual(["satcat", "gcat", "gcatOrgs", "gcatPayloads", "ceos"]);
    expect(statuses.ceos).toMatchObject({ updated: NOW });
    expect(statuses.ceos).not.toHaveProperty("lastError");
  });

  it("carries on past a table whose store throws", async () => {
    const { store, files } = memoryStore();
    const writeUpstream = store.writeUpstream;
    store.writeUpstream = async (name, bytes) => {
      if (name === "satcat") {
        throw new Error("KV put failed");
      }
      return writeUpstream(name, bytes);
    };
    const bodies = new Map<string, string>([
      [SATCAT.url, SATCAT_CSV],
      [GCAT_CATALOG.url, gcatCatalog(GCAT_CATALOG_LINES.ISS)],
      [GCAT_ORGS.url, gcatOrgs(...Object.values(GCAT_ORGS_LINES))],
      [GCAT_PAYLOADS.url, gcatPayloads(GCAT_PAYLOADS_LINES.ISS)],
      ...ceosAnswers(),
    ]);
    const statuses = await refreshUpstreams(store, async (url) => ({ status: 200, text: async () => bodies.get(url)!, headers: { get: () => null } }));

    expect(statuses.satcat).toMatchObject({ lastError: "store failed: KV put failed" });
    expect([...files.keys()]).toEqual(["gcat", "gcatOrgs", "gcatPayloads", "ceos"]);
  });
});
