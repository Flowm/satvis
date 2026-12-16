// A long table drawn only near its scroller's view. A ground station over 3,000
// satellites lists 30,000 passes, and the one-second refresh re-patched every row and
// laid the whole table out again: 300-780 ms stalls a second. Below `WINDOW_FROM` rows
// the table draws whole, as before.

import { computed, onBeforeUnmount, type Ref, ref, watch } from "vue";

/** Rows from which the table draws only a window of them. */
export const WINDOW_FROM = 300;

/** Rows drawn beyond either edge of the view. */
const OVERSCAN = 30;

/** Until a drawn row is measured. Pixels. */
const DEFAULT_ROW_HEIGHT = 22;

/** The nearest ancestor that scrolls vertically. */
function scrollerOf(element: HTMLElement): HTMLElement | undefined {
  for (let at = element.parentElement; at; at = at.parentElement) {
    const { overflowY } = getComputedStyle(at);
    if (overflowY === "auto" || overflowY === "scroll") {
      return at;
    }
  }
  return undefined;
}

/** The index of the row keyed `key`, looked for outward from `near`: between refreshes a few rows above the view come or go. -1 if none. */
function indexOfKey(rows: readonly { key: string }[], key: string, near: number): number {
  for (let step = 0; near - step >= 0 || near + step < rows.length; step += 1) {
    if (rows[near + step]?.key === key) {
      return near + step;
    }
    if (rows[near - step]?.key === key) {
      return near - step;
    }
  }
  return -1;
}

/** The rows of `rows` to draw into `body`, and the heights of the spacers that stand in for the rest. */
export function useRowWindow<Row extends { key: string }>(rows: Ref<readonly Row[]>, body: Ref<HTMLTableSectionElement | null>) {
  const windowed = computed(() => rows.value.length >= WINDOW_FROM);
  /** Even, so the drawn rows keep the stripes of the whole table. */
  const start = ref(0);
  const end = ref(WINDOW_FROM);
  const rowHeight = ref(DEFAULT_ROW_HEIGHT);
  let scroller: HTMLElement | undefined;
  let frame = 0;

  /** Where the first row would start in the scroller's content. Pixels. */
  function rowsTop(): number {
    return body.value!.getBoundingClientRect().top - scroller!.getBoundingClientRect().top + scroller!.scrollTop - start.value * rowHeight.value;
  }

  function update(): void {
    frame = 0;
    if (!windowed.value || !body.value || !scroller) {
      return;
    }
    const firstSeen = Math.floor((scroller.scrollTop - rowsTop()) / rowHeight.value);
    let from = Math.max(0, Math.min(firstSeen, rows.value.length) - OVERSCAN);
    from -= from % 2;
    start.value = from;
    end.value = Math.min(rows.value.length, Math.max(0, firstSeen) + Math.ceil(scroller.clientHeight / rowHeight.value) + OVERSCAN);
  }

  function schedule(): void {
    frame ||= requestAnimationFrame(update);
  }

  const resized = new ResizeObserver(schedule);
  watch(
    body,
    (element) => {
      scroller?.removeEventListener("scroll", schedule);
      resized.disconnect();
      scroller = element ? scrollerOf(element) : undefined;
      if (scroller) {
        scroller.addEventListener("scroll", schedule, { passive: true });
        resized.observe(scroller);
        update();
      }
    },
    { flush: "post" },
  );
  // Scroll anchoring is off (it would follow the spacer), so keep the row at the top of the
  // view in place by hand, as passes above it end or a prediction adds some.
  watch(
    rows,
    (now, before) => {
      if (windowed.value && body.value && scroller && before.length >= WINDOW_FROM) {
        const top = (scroller.scrollTop - rowsTop()) / rowHeight.value;
        const key = before[Math.floor(top)]?.key;
        const moved = key === undefined || top <= 0 ? -1 : indexOfKey(now, key, Math.floor(top));
        if (moved !== -1) {
          scroller.scrollTop += (moved - Math.floor(top)) * rowHeight.value;
        }
      }
      update();
    },
    { flush: "post" },
  );

  const shown = computed(() => (windowed.value ? rows.value.slice(start.value, end.value) : rows.value));

  // Rows of one line each, but a long name may wrap: the median stands for all, as a mean
  // moved with the rows drawn. A new height keeps the row at the top of the view in place.
  watch(
    shown,
    (drawn) => {
      if (!windowed.value || !body.value || !scroller || drawn.length === 0) {
        return;
      }
      const heights = Array.from(body.value.rows, (row) => row.getBoundingClientRect().height).toSorted((a, b) => a - b);
      const height = heights[Math.floor(heights.length / 2)] ?? 0;
      if (height > 0 && Math.abs(height - rowHeight.value) > 0.01) {
        // Read before the height changes: the drawn spacer still has the old one.
        const origin = rowsTop();
        const topRow = (scroller.scrollTop - origin) / rowHeight.value;
        rowHeight.value = height;
        if (topRow > 0) {
          scroller.scrollTop = origin + topRow * height;
        }
        update();
      }
    },
    { flush: "post" },
  );

  onBeforeUnmount(() => {
    scroller?.removeEventListener("scroll", schedule);
    resized.disconnect();
    cancelAnimationFrame(frame);
  });

  /**
   * Scrolls the row at `index` into view as `scrollIntoView` would; false when the
   * table draws whole, where the caller can scroll the row element itself.
   */
  function scrollToRow(index: number, block: "center" | "nearest"): boolean {
    if (!windowed.value || !body.value || !scroller) {
      return false;
    }
    const rowTop = rowsTop() + index * rowHeight.value;
    const view = scroller.clientHeight;
    if (block === "center") {
      scroller.scrollTop = rowTop - (view - rowHeight.value) / 2;
    } else if (rowTop < scroller.scrollTop) {
      scroller.scrollTop = rowTop;
    } else if (rowTop + rowHeight.value > scroller.scrollTop + view) {
      scroller.scrollTop = rowTop + rowHeight.value - view;
    }
    update();
    return true;
  }

  return {
    windowed,
    shown,
    above: computed(() => (windowed.value ? start.value * rowHeight.value : 0)),
    below: computed(() => (windowed.value ? Math.max(0, rows.value.length - end.value) * rowHeight.value : 0)),
    scrollToRow,
  };
}
