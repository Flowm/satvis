// Cesium's LabelVisualizer reads and writes the text and all nineteen style properties
// of every label on every tick. Here a label whose text and style are constant only has
// its position written; Cesium's own update handles everything else: a label new,
// changed, hidden, clamped to the ground or styled by time.

import { Cartesian3, JulianDate } from "@cesium/core";
import { Billboard, type Entity, type EntityCluster, type EntityCollection, HeightReference, type Label, type LabelGraphics, LabelVisualizer, type Property } from "@cesium/engine";

import { indexVisualizerItems } from "./visualizerItems";

/** LabelVisualizer's per-entity record, with whether the fast path may take it. */
interface Item {
  entity: Entity;
  label: Label | undefined;
  constantStyle?: boolean;
}

/** The private fields of LabelVisualizer this reads. */
interface LabelVisualizerInternals {
  /** Indexed by `indexVisualizerItems`; Cesium's update reads only `values`. */
  _items: { values: Item[]; get?(id: string): Item | undefined };
  _cluster: EntityCluster & { _clusterDirty: boolean };
}

/** The text and style properties LabelVisualizer reads every tick, `show` and the position aside. */
const STYLE_KEYS = [
  "_text",
  "_scale",
  "_font",
  "_style",
  "_fillColor",
  "_outlineColor",
  "_outlineWidth",
  "_showBackground",
  "_backgroundColor",
  "_backgroundPadding",
  "_pixelOffset",
  "_eyeOffset",
  "_heightReference",
  "_horizontalOrigin",
  "_verticalOrigin",
  "_translucencyByDistance",
  "_pixelOffsetScaleByDistance",
  "_scaleByDistance",
  "_distanceDisplayCondition",
  "_disableDepthTestDistance",
] as const;

/** The private fields of a glyph's billboard that moving it writes. */
interface PlacedBillboard {
  _position: Cartesian3;
  _actualPosition: Cartesian3;
  _dirty: boolean;
  _billboardCollection: { _updateBillboard(billboard: PlacedBillboard, property: number): void } | undefined;
}

/** The private fields of a label that moving it writes. */
interface PlacedLabel {
  _position: Cartesian3;
  _glyphs: { billboard: PlacedBillboard | undefined }[];
  _backgroundBillboard: PlacedBillboard | undefined;
}

/** Which of a billboard's properties changed, as its collection counts them; absent from Cesium's declarations. */
const POSITION_INDEX = (Billboard as unknown as { POSITION_INDEX: number }).POSITION_INDEX;

/** Moves a billboard as its position setter does, without the clamping a label with no height reference skips. */
function moveBillboard(billboard: PlacedBillboard, x: number, y: number, z: number): void {
  const stored = billboard._position;
  stored.x = x;
  stored.y = y;
  stored.z = z;
  const actual = billboard._actualPosition;
  actual.x = x;
  actual.y = y;
  actual.z = z;
  const collection = billboard._billboardCollection;
  if (collection !== undefined) {
    collection._updateBillboard(billboard, POSITION_INDEX);
    billboard._dirty = true;
  }
}

/**
 * Moves a label and its glyphs as its position setter does. The setter runs every glyph
 * through Billboard's setter, whose clamping check and megamorphic `equals` and `clone`
 * cost 120,000 calls a frame at 12,000 labels. As `movePoint`: compare only when the
 * time has not moved.
 */
function moveLabel(label: PlacedLabel, position: Cartesian3, compare: boolean): void {
  if (compare && Cartesian3.equals(label._position, position)) {
    return;
  }
  const { x, y, z } = position;
  const stored = label._position;
  stored.x = x;
  stored.y = y;
  stored.z = z;
  const glyphs = label._glyphs;
  for (let index = 0; index < glyphs.length; index += 1) {
    const billboard = glyphs[index]!.billboard;
    if (billboard !== undefined) {
      moveBillboard(billboard, x, y, z);
    }
  }
  if (label._backgroundBillboard !== undefined) {
    moveBillboard(label._backgroundBillboard, x, y, z);
  }
}

/** Shared by every label: the label's position setter copies it. */
const positionScratch = new Cartesian3();

/** Whether neither the text nor any style property can change by itself, and the label is not clamped. */
function constantStyle(graphics: LabelGraphics, time: JulianDate): boolean {
  const properties = graphics as unknown as Record<(typeof STYLE_KEYS)[number], Property | undefined>;
  return (
    STYLE_KEYS.every((key) => properties[key] === undefined || properties[key].isConstant) &&
    (properties._heightReference?.getValue(time) ?? HeightReference.NONE) === HeightReference.NONE
  );
}

/** A LabelVisualizer that skips the text and style of a label whose text and style cannot change by themselves. */
export class ConstantStyleLabelVisualizer extends LabelVisualizer {
  /** The entities whose labels this draws. */
  readonly #collection: EntityCollection;

  /** The time of the last update, to tell a repeated frame from a moved clock. */
  readonly #lastTime = new JulianDate();

  /** Labels Cesium's update takes this tick, reused across ticks. */
  readonly #slow: Item[] = [];

  /** Draws the labels of `collection`'s entities into `cluster`, as LabelVisualizer does. */
  constructor(cluster: EntityCluster, collection: EntityCollection) {
    super(cluster, collection);
    indexVisualizerItems(this);
    this.#collection = collection;
    // Registered after the base class's listener, so a changed entity's item exists.
    collection.collectionChanged.addEventListener(this.#onCollectionChanged, this);
  }

  /** A changed entity may have new style properties, so it goes through Cesium's update once. */
  #onCollectionChanged(_collection: EntityCollection, _added: Entity[], _removed: Entity[], changed: Entity[]): void {
    const items = (this as unknown as LabelVisualizerInternals)._items;
    for (const entity of changed) {
      const item = items.get?.(entity.id);
      if (item) {
        item.constantStyle = false;
      }
    }
  }

  /** Writes the position of each label whose text and style are constant, and has Cesium update the rest. */
  override update(time: JulianDate): boolean {
    const internals = this as unknown as LabelVisualizerInternals;
    const all = internals._items;
    const cluster = internals._cluster;
    const slow = this.#slow;
    slow.length = 0;
    // Clustering hides and shows the labels itself.
    const fast = !cluster.enabled;
    const compare = JulianDate.equals(time, this.#lastTime);
    JulianDate.clone(time, this.#lastTime);
    for (const item of all.values) {
      const label = item.label;
      if (!fast || !item.constantStyle || label === undefined) {
        slow.push(item);
        continue;
      }
      const entity = item.entity;
      const position = entity.isShowing && entity.isAvailable(time) && (entity.label!.show?.getValue(time) ?? true) ? entity.position?.getValue(time, positionScratch) : undefined;
      if (position === undefined) {
        // Hiding is Cesium's to do: it returns the label to the cluster.
        item.constantStyle = false;
        slow.push(item);
        continue;
      }
      if (!entity.position!.isConstant) {
        cluster._clusterDirty = true;
      }
      moveLabel(label as unknown as PlacedLabel, position, compare);
    }
    if (slow.length > 0) {
      internals._items = { values: slow };
      try {
        super.update(time);
      } finally {
        internals._items = all;
      }
      for (const item of slow) {
        item.constantStyle = item.label !== undefined && constantStyle(item.entity.label!, time);
      }
    }
    return true;
  }

  /** Stops following the collection, and frees the labels. */
  override destroy(): void {
    this.#collection.collectionChanged.removeEventListener(this.#onCollectionChanged, this);
    super.destroy();
  }
}
