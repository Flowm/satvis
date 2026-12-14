import { storeToRefs } from "pinia";
import { computed, type ComputedRef, effectScope, type Ref, ref, type ShallowRef, shallowRef, watch } from "vue";

import { useController } from "@/composables/useController";
import { type GranuleLayer, granuleLayerOwner } from "@/config/instrumentImagery";
import { stationLabel } from "@/modules/GroundStationEntity";
import { isDayOverpass, stationOverpasses, stationReplay } from "@/modules/overpassReplay";
import type { RecordedOverpass } from "@/modules/passImagery";
import type { ReplayCamera } from "@/modules/ReplayCamera";
import type { GroundPoint } from "@/modules/util/cmrGranules";
import { useCesiumStore } from "@/stores/cesium";
import { useSatStore } from "@/stores/sat";

/** A granule layer on the globe, and the satellite and instrument whose it is. */
interface GranuleLayerOn {
  layer: GranuleLayer;
  satellite: string;
  instrument: string;
}

/** An overpass replay: its granule layer, over the station the url names, and the overpasses its bar steps through. */
interface OverpassReplay extends GranuleLayerOn {
  station: { name: string; point: GroundPoint };
  /**
   * By start: the recorded overpasses by day of the Passes table the replay was started
   * from, a station's of each satellite or a satellite's over each station (replaySteps);
   * opened from a link, its layer's over its station.
   */
  steps: RecordedOverpass[];
}

/** A layer's overpasses by day over a station, as fetched for a replay opened from a link. */
interface Listed {
  key: string;
  steps: RecordedOverpass[];
}

/** Shared by every caller, as each would otherwise read the catalog and ask CMR for itself. */
let shared:
  | {
      layerOn: ComputedRef<GranuleLayerOn | undefined>;
      replay: ComputedRef<OverpassReplay | undefined>;
      setTarget: (station: string, token: string, point?: GroundPoint) => void;
      stationStillAtPoint: (entry: RecordedOverpass) => boolean;
      steps: ShallowRef<RecordedOverpass[] | undefined>;
      camera: Ref<ReplayCamera>;
    }
  | undefined;

/**
 * Overpass replay (ADR 0023): the satellite on, its granule layer on, the station in the
 * url, and the clock and camera as a plan says, so a replay is a link. It lasts while its
 * layer is on, wherever the layer is taken off.
 */
export function useOverpassReplay() {
  const cc = useController();
  const satStore = useSatStore();
  const cesiumStore = useCesiumStore();

  shared ??= effectScope(true).run(() => {
    const { catalogRevision, groundStations } = storeToRefs(satStore);
    const { replayStation, replayLayer } = storeToRefs(cesiumStore);
    const target = shallowRef<{ station: string; token: string; point: GroundPoint; reference: string }>();
    const stationKey = (name: string, point: GroundPoint) => `${name}|${point.latitude}|${point.longitude}`;
    // The second Munich is Munich_2. Station names cannot contain the gs separator.
    const stations = computed(() => {
      const counts = new Map<string, number>();
      const byReference = new Map<string, { name: string; point: GroundPoint }>();
      const byPoint = new Map<string, string>();
      for (const gs of groundStations.value) {
        const name = stationLabel(gs.name, gs.lat, gs.lon);
        const point = { latitude: gs.lat, longitude: gs.lon };
        const occurrence = (counts.get(name) ?? 0) + 1;
        counts.set(name, occurrence);
        const reference = occurrence === 1 ? name : `${name}_${occurrence}`;
        byReference.set(reference, { name, point });
        byPoint.set(stationKey(name, point), reference);
      }
      return { byReference, byPoint };
    });
    function referenceOf({ station, point }: { station: string; point: GroundPoint }): string | undefined {
      return stations.value.byPoint.get(stationKey(station, point));
    }
    const stationStillAtPoint = (entry: RecordedOverpass) => referenceOf(entry) !== undefined;

    function setTarget(station: string, token: string, point?: GroundPoint): void {
      const reference = point ? referenceOf({ station, point }) : undefined;
      target.value = point && reference ? { station, token, point, reference } : undefined;
      replayStation.value = reference ?? "";
      replayLayer.value = token;
    }

    // Keep a local reorder and its new occurrence number in the same history entry.
    watch(
      groundStations,
      () => {
        const active = target.value;
        if (!active || satStore.stationSource !== "edit") return;
        const reference = referenceOf(active);
        if (reference && reference !== active.reference) setTarget(active.station, active.token, active.point);
      },
      { flush: "sync" },
    );

    const layerOn = computed((): GranuleLayerOn | undefined => {
      void catalogRevision.value;
      for (const candidate of cesiumStore.instrumentImagery.toReversed()) {
        if (replayStation.value && replayLayer.value && candidate !== replayLayer.value) continue;
        const owner = granuleLayerOwner(cc.sats.catalog.entries, candidate);
        if (owner !== undefined) {
          return { layer: owner.layer, satellite: owner.entry.name, instrument: owner.instrument };
        }
      }
      return undefined;
    });
    const selected = computed(() => stations.value.byReference.get(replayStation.value));
    const steps = shallowRef<RecordedOverpass[]>();
    const available = computed(() => steps.value?.filter(stationStillAtPoint));
    const camera = ref<ReplayCamera>("nadir");
    /** Whether the steps a replay was started with hold the layer and station on. */
    const stepped = computed(() => available.value?.some((entry) => entry.layer.token === layerOn.value?.layer.token && referenceOf(entry) === replayStation.value) ?? false);

    const key = computed(() => layerOn.value && selected.value && `${layerOn.value.layer.token}|${stationKey(selected.value.name, selected.value.point)}`);
    const listed = shallowRef<Listed>();
    let asking: AbortController | undefined;
    watch(
      [key, replayStation, replayLayer],
      ([now, reference, token]) => {
        asking?.abort();
        // A bookmark can replace just the coordinates. A local move ends the replay.
        const active = target.value;
        const replaced = active && (active.reference !== reference || active.token !== token);
        const moved = active && referenceOf(active) !== reference;
        const removed = !selected.value || !cesiumStore.instrumentImagery.includes(token);
        if (active && (replaced || removed || moved)) {
          target.value = undefined;
          steps.value = undefined;
          cc.endReplayCamera({ returnView: false });
          if (!replaced && (removed || satStore.stationSource === "edit")) {
            setTarget("", "");
            return;
          }
        }
        if (now === undefined || !selected.value) return;
        const { name: station, point: centre } = selected.value;
        const { layer, satellite } = layerOn.value!;
        if (!target.value) setTarget(station, layer.token, centre);
        if (!token || stepped.value || listed.value?.key === now) return;
        const controller = new AbortController();
        asking = controller;
        void stationOverpasses(layer, centre, controller.signal).then((overpasses) => {
          if (controller.signal.aborted) return;
          const entries = (overpasses ?? []).filter(isDayOverpass).map((overpass) => ({ pair: now, satellite, station, point: centre, layer, overpass, day: true }));
          listed.value = { key: now, steps: entries };
        });
      },
      { immediate: true },
    );
    const replay = computed((): OverpassReplay | undefined => {
      const on = layerOn.value;
      const station = selected.value;
      if (!on || !station) return undefined;
      if (stepped.value) return { ...on, station, steps: available.value! };
      if (listed.value?.key === key.value) return { ...on, station, steps: listed.value!.steps };
      return undefined;
    });
    return { layerOn, replay, steps, camera, setTarget, stationStillAtPoint };
  })!;

  /** Turns `to`'s satellite and layer on in place of the replay's, and replays it at `multiplier`. */
  function replayStep(to: RecordedOverpass, multiplier: number): void {
    const before = cesiumStore.replayLayer;
    if (cesiumStore.replayStation && before && before !== to.layer.token) {
      cesiumStore.toggleInstrumentImagery(before, false);
    }
    satStore.activateSatellite(to.satellite, cc.sats.catalog);
    cesiumStore.toggleInstrumentImagery(to.layer.token, true);
    shared!.setTarget(to.station, to.layer.token, to.point);
    const plan = stationReplay(to.overpass, to.point, to.satellite);
    // A link copied before the clock's next throttled write needs the pass time too.
    cesiumStore.setTime(new Date(plan.time).toISOString());
    cc.replay({ ...plan, multiplier }, shared!.camera.value);
  }

  /** Starts a replay of `first`, in place of the one on, its bar stepping through `steps` (replaySteps). */
  function start(first: RecordedOverpass, steps: RecordedOverpass[]): void {
    if (!shared!.stationStillAtPoint(first)) return;
    cc.keepViewBeforeReplay();
    shared!.steps.value = steps;
    replayStep(first, 30);
  }

  /** Goes to another of the replay's steps, at the speed the clock runs. */
  function stepTo(to: RecordedOverpass): void {
    if (shared!.stationStillAtPoint(to)) replayStep(to, cc.viewer.clock.multiplier);
  }

  /** Watches the replay on from `camera`, and any replay after. */
  function watchFrom(camera: ReplayCamera): void {
    shared!.camera.value = camera;
    const on = shared!.replay.value;
    if (on !== undefined) cc.aimReplay({ satellite: on.satellite, centre: on.station.point }, camera);
  }

  /**
   * Takes the replay's layer off, and no other; with `returnView` the camera flies back to
   * where it was when the replay started, else it stays. The clock is the caller's to put back.
   */
  function stop({ returnView }: { returnView: boolean }): void {
    const token = cesiumStore.replayLayer;
    if (token) cesiumStore.toggleInstrumentImagery(token, false);
    shared!.setTarget("", "");
    shared!.steps.value = undefined;
    cc.endReplayCamera({ returnView });
  }

  return { layerOn: shared.layerOn, replay: shared.replay, camera: shared.camera, start, stepTo, watchFrom, stop };
}
