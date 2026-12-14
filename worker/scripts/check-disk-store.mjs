// The disk adapter against the GroupStore contract (test/storeContract.ts). node:test,
// not @cloudflare/vitest-plugin: it writes files, which workerd cannot.

import assert from "node:assert/strict";
import { mkdtempSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import path from "node:path";
import { after, test } from "node:test";

import { STORE_CONTRACT } from "../test/storeContract.ts";
import { diskGroupStore } from "./diskStore.mjs";

const scratch = mkdtempSync(path.join(tmpdir(), "satvis-disk-store-"));
after(() => rmSync(scratch, { recursive: true, force: true }));

test("a missing or damaged group leaves the other groups available in the index and presets", async () => {
  const dir = mkdtempSync(path.join(scratch, "snapshot-"));
  const store = diskGroupStore(dir, path.join(dir, "cache"));
  const good = { name: "stations", count: 1 };
  await store.writeGroup("stations", [{ NORAD_CAT_ID: 25544 }]);
  const index = {
    updated: "",
    groups: [good, { name: "weather", count: 1, lastError: "offline" }],
    presets: { default: { title: "Satvis", groups: [{ name: "weather" }, { name: "stations", searchOnly: true }] } },
  };
  const partial = { updated: "", groups: [good], presets: { default: { title: "Satvis", groups: [{ name: "stations", searchOnly: true }] } } };
  await store.writeIndex(index);
  assert.deepEqual(await store.readIndex(), partial);
  for (const invalid of ["<html>", "[{}]", "[]", '[{"TLE_LINE1":"","TLE_LINE2":""}]', '[{"OBJECT_NAME":1,"NORAD_CAT_ID":42}]']) {
    writeFileSync(path.join(dir, "weather.json"), invalid);
    // eslint-disable-next-line no-await-in-loop -- each case replaces the same file
    await store.writeIndex(index);
    // eslint-disable-next-line no-await-in-loop -- check the published snapshot before the next write
    assert.deepEqual(await store.readIndex(), partial);
  }
  await store.writeGroup("weather", [{ TLE_LINE1: "1 25544U", TLE_LINE2: "2 25544" }]);
  await store.writeIndex(index);
  assert.deepEqual(await store.readIndex(), index);
  await store.writeGroup("weather", [{ NORAD_CAT_ID: 1 }]);
  await store.writeIndex(index);
  assert.deepEqual(await store.readIndex(), index);
});

for (const [title, check] of Object.entries(STORE_CONTRACT)) {
  test(`the disk group store ${title}`, async () => {
    const dir = mkdtempSync(path.join(scratch, "case-"));
    await check(diskGroupStore(path.join(dir, "gp"), path.join(dir, "upstream")), (actual, expected, message) => assert.deepStrictEqual(actual, expected, message));
  });
}
