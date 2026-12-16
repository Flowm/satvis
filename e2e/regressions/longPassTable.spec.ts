// A station over thousands of satellites lists tens of thousands of passes, and the
// table draws only the rows near its view (useRowWindow): whole, the one-second refresh
// stalled the page for 300-780 ms. Scrolled or moved to now, the rows still show, and
// stay put while passes above them end.

import type { Page } from "@playwright/test";

import { moveClock, openApp, waitTicks } from "../support/app";
import { satelliteGroupRecords } from "../support/satelliteGroup";
import { expect, test } from "../support/test";

test.use({ viewport: { width: 1280, height: 800 } });

/** Opens a station over 1,000 satellites and selects it. */
async function selectStation(page: Page): Promise<void> {
  const records = satelliteGroupRecords(1000);
  await openApp(page, "tags=Resource&elements=Point&gs=48.1372,11.5756,Munich", {
    setup: async (target) => {
      await target.route("**/api/gp/resource.json", (route) => route.fulfill({ json: records }));
    },
  });
  await page.evaluate(() => window.cc!.sats.groundStations[0]!.select());
}

test("a station's long pass table draws the rows in view, and Past brings the next pass into view", async ({ page }) => {
  await selectStation(page);
  const panel = page.locator(".entity-info-panel");
  const rows = panel.locator("tbody tr[data-start-ms]");
  await expect(rows.first()).toBeVisible({ timeout: 60_000 });
  const listed = Number((await panel.getByRole("tab", { name: /Passes/ }).textContent())?.match(/\d+/)?.[0]);
  expect(listed).toBeGreaterThan(1000);
  expect(await rows.count()).toBeLessThan(200);

  // Halfway down, the rows drawn are the ones in view.
  const body = panel.locator(".info-body", { has: page.locator("table") });
  await body.evaluate((element) => (element.scrollTop = element.scrollHeight / 2));
  await expect
    .poll(() =>
      body.evaluate((element) => {
        const view = element.getBoundingClientRect();
        return [...element.querySelectorAll("tbody tr[data-start-ms]")].filter((row) => {
          const box = row.getBoundingClientRect();
          return box.bottom > view.top && box.top < view.bottom;
        }).length;
      }),
    )
    .toBeGreaterThan(10);

  await panel.getByRole("switch", { name: "Past" }).click();
  await expect(panel.locator("tbody tr.is-next")).toBeInViewport();
});

// Scroll anchoring is off in a windowed table, so useRowWindow holds the view itself.
test("a long pass table keeps the rows in view while passes above them end", async ({ page }) => {
  await selectStation(page);
  const panel = page.locator(".entity-info-panel");
  await expect(panel.locator("tbody tr[data-start-ms]").first()).toBeVisible({ timeout: 60_000 });
  const body = panel.locator(".info-body", { has: page.locator("table") });
  await body.evaluate((element) => (element.scrollTop = element.scrollHeight / 3));
  await waitTicks(page, 10);
  const topRow = () =>
    body.evaluate((element) => {
      const view = element.getBoundingClientRect();
      const row = [...element.querySelectorAll<HTMLTableRowElement>("tbody tr[data-start-ms]")].find((candidate) => candidate.getBoundingClientRect().top >= view.top + 60);
      return row ? `${row.dataset.startMs} ${row.cells[0]?.textContent}` : "none";
    });
  const before = await topRow();
  const listed = () => panel.getByRole("tab", { name: /Passes/ }).textContent();
  const listedBefore = await listed();

  // Ten minutes on, the passes at the head of the table have ended and left it.
  await moveClock(page, 10);
  await expect.poll(listed).not.toBe(listedBefore);
  await waitTicks(page, 5);
  expect(await topRow()).toBe(before);
});
