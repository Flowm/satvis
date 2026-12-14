import assert from "node:assert/strict";
import { test } from "node:test";

import { pushTable } from "./push-catalog.mjs";

test("a catalog upload requires the worker to confirm the same table", async (t) => {
  const spec = { name: "satcat", url: "https://example.test/catalog", timeoutMs: 1000 };
  const ack = { name: spec.name, rows: 7, checked: "2026-10-10T12:00:00Z" };
  let answer;
  t.mock.method(globalThis, "fetch", async (url) => (url === spec.url ? new Response(null, { status: 304 }) : answer()));
  for (const body of ["<html>", null, {}, { ...ack, name: "other" }, { ...ack, lastError: "unreadable" }, { ...ack, rows: -1 }]) {
    answer = () => (typeof body === "string" ? new Response(body) : Response.json(body));
    // eslint-disable-next-line no-await-in-loop -- each response uses the same fetch mock
    assert.equal(await pushTable(spec), false);
  }
  answer = () => Promise.reject(new Error("offline"));
  assert.equal(await pushTable(spec), false);
  answer = () => Response.json(ack);
  assert.equal(await pushTable(spec), true);
});
