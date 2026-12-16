import { Cartesian2, Cartesian3, Color, JulianDate } from "@cesium/core";
import { BillboardCollection, CallbackProperty, ConstantProperty, Entity, EntityCluster, EntityCollection, LabelGraphics, LabelVisualizer } from "@cesium/engine";
import { beforeAll, describe, expect, test, vi } from "vitest";

import { ConstantStyleLabelVisualizer } from "./ConstantStyleLabelVisualizer";

// A Label parses its font through the DOM; no glyph is drawn here.
beforeAll(() => {
  vi.stubGlobal("document", {
    createElement: () => ({ style: {} }),
    body: { appendChild() {}, removeChild() {} },
    defaultView: { getComputedStyle: () => ({ getPropertyValue: () => "" }) },
  });
});

const START = JulianDate.fromIso8601("2026-10-26T00:00:00Z");
const at = (seconds: number) => JulianDate.addSeconds(START, seconds, new JulianDate());

/** One collection of three moving labels, one with an offset that changes by itself. */
function world(Visualizer: typeof LabelVisualizer) {
  const cluster = new EntityCluster();
  const entities = new EntityCollection();
  const moving = (offset: number) =>
    new CallbackProperty((time, result?: Cartesian3) => Cartesian3.fromElements(7e6 + offset, JulianDate.secondsDifference(time!, START) * 1000, 0, result), false);
  const plain = entities.add(
    new Entity({ id: "plain", position: moving(0) as never, label: new LabelGraphics({ text: "Plain", fillColor: Color.RED, outlineColor: Color.DIMGREY, outlineWidth: 2 }) }),
  );
  const drifting = entities.add(
    new Entity({
      id: "drifting",
      position: moving(1) as never,
      label: new LabelGraphics({
        text: "Drifting",
        pixelOffset: new CallbackProperty((time, result?: Cartesian2) => Cartesian2.fromElements(JulianDate.secondsDifference(time!, START), 0, result), false),
      }),
    }),
  );
  const toggled = entities.add(
    new Entity({
      id: "toggled",
      position: moving(2) as never,
      label: new LabelGraphics({ text: "Toggled", show: new CallbackProperty((time) => JulianDate.secondsDifference(time!, START) < 3, false) }),
    }),
  );
  const visualizer = new Visualizer(cluster, entities);
  /** What each entity's label draws, undefined where it has none. */
  const drawn = () =>
    Object.fromEntries(
      [plain, drifting, toggled].map((entity) => {
        const label = (cluster as unknown as { _labelCollection?: { _labels: { id: unknown; show: boolean }[] } })._labelCollection?._labels.find(
          (candidate) => candidate.id === entity && candidate.show,
        ) as { position: Cartesian3; text: string; fillColor: Color; outlineWidth: number; pixelOffset: Cartesian2 } | undefined;
        return [
          entity.id,
          label && {
            position: Cartesian3.clone(label.position),
            text: label.text,
            fillColor: label.fillColor.clone(),
            outlineWidth: label.outlineWidth,
            pixelOffset: Cartesian2.clone(label.pixelOffset),
          },
        ];
      }),
    );
  return { visualizer, cluster, entities, plain, drifting, toggled, drawn };
}

describe("ConstantStyleLabelVisualizer", () => {
  test("refreshes the labels after bulk removal and reusing a satellite id", () => {
    const { entities, visualizer, plain, drifting, drawn } = world(ConstantStyleLabelVisualizer);
    visualizer.update(START);
    entities.suspendEvents();
    entities.remove(plain);
    entities.remove(drifting);
    entities.resumeEvents();
    visualizer.update(at(1));
    expect(drawn().plain).toBeUndefined();
    expect(drawn().drifting).toBeUndefined();
    expect(drawn().toggled).toBeDefined();

    entities.add(plain);
    visualizer.update(at(2));
    expect(drawn().plain?.position.y).toBe(2000);
    expect(drawn().drifting).toBeUndefined();
  });

  test("draws what Cesium's LabelVisualizer draws, tick by tick", () => {
    const cesium = world(LabelVisualizer);
    const ours = world(ConstantStyleLabelVisualizer);
    const script: ((w: ReturnType<typeof world>) => void)[] = [
      () => {},
      () => {},
      (w) => (w.plain.label!.fillColor = new ConstantProperty(Color.BLUE)),
      () => {},
      (w) => (w.plain.show = false),
      () => {},
      (w) => (w.plain.show = true),
      (w) => (w.plain.label!.text = new ConstantProperty("Renamed")),
      () => {},
    ];
    script.forEach((step, second) => {
      for (const w of [cesium, ours]) {
        step(w);
        w.visualizer.update(at(second));
      }
      expect(ours.drawn(), `after second ${second}`).toEqual(cesium.drawn());
    });
    // The script must have exercised what it claims to.
    expect(ours.drawn().toggled).toBeUndefined();
    expect(ours.drawn().plain?.text).toBe("Renamed");
    expect(ours.drawn().drifting?.pixelOffset.x).toBe(8);
  });

  test("moves a label's glyphs with it, and marks them for the next draw", () => {
    const { cluster, visualizer, plain } = world(ConstantStyleLabelVisualizer);
    visualizer.update(START);
    visualizer.update(at(1));
    // Glyphs are made when the collection draws; this one stands in for them.
    const glyphs = new BillboardCollection();
    const glyph = glyphs.add({ position: new Cartesian3() });
    const label = (cluster as unknown as { _labelCollection: { _labels: { id: unknown; _glyphs: unknown[] }[] } })._labelCollection._labels.find(
      (candidate) => candidate.id === plain,
    )!;
    label._glyphs = [{ billboard: glyph }];
    visualizer.update(at(2));
    expect(glyph.position).toEqual(new Cartesian3(7e6, 2000, 0));
    expect((glyphs as unknown as { _billboardsToUpdate: unknown[] })._billboardsToUpdate).toContain(glyph);
  });
});
