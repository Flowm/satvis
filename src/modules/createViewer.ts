// The only module that constructs a Viewer; everything downstream takes it as an argument.

import { DataSourceDisplay, GeometryVisualizer, LabelVisualizer, PathVisualizer, PointVisualizer, PolylineVisualizer, Tonemapper } from "@cesium/engine";
import { Viewer } from "@cesium/widgets";

import { ConstantStyleLabelVisualizer } from "@/modules/util/ConstantStyleLabelVisualizer";
import { ConstantStylePointVisualizer } from "@/modules/util/ConstantStylePointVisualizer";
import { DeviceDetect } from "@/modules/util/DeviceDetect";
import { geometryVisualizer } from "@/modules/util/geometryVisualizer";
import { MapPathVisualizer } from "@/modules/util/MapPathVisualizer";

/**
 * No `animation` or `timeline` widget: `ClockDeck.vue` replaces both.
 * `DeviceDetect.minimalUI` only hides the fullscreen button.
 */
export function createViewer(container: string | Element): Viewer {
  useSatelliteVisualizers();
  const viewer = new Viewer(container, {
    animation: false,
    // The store's layer stack is the only default; sceneSync applies it a tick later.
    baseLayer: false,
    baseLayerPicker: false,
    // Outside #cesiumContainer's stacking context, so the lightbox covers the app's toolbars and clock deck
    creditViewport: document.body,
    fullscreenButton: !DeviceDetect.minimalUI(),
    fullscreenElement: document.body,
    geocoder: false,
    homeButton: false,
    infoBox: false,
    navigationHelpButton: false,
    navigationInstructionsInitiallyVisible: false,
    sceneModePicker: false,
    selectionIndicator: false,
    timeline: false,
    contextOptions: {
      webgl: {
        alpha: true,
        // The canvas only receives the post-process stage's opaque full-screen copy, so its own
        // MSAA changes no pixel and costs 69 MiB of GPU memory on an iPad mini 6. `scene.msaaSamples`
        // antialiases the scene offscreen.
        antialias: false,
      },
    },
  });

  // Shorter than Cesium's "Data attribution": the clock deck's breakpoints in main.css are
  // measured off this width. CreditDisplay sets the text only once.
  const expandLink = viewer.container.querySelector(".cesium-credit-expand-link");
  if (expandLink) {
    expandLink.textContent = "Attribution";
  }

  viewer.clock.shouldAnimate = true;
  viewer.scene.globe.enableLighting = true;
  viewer.scene.highDynamicRange = true;
  // Cesium's polylines have no antialiasing and MSAA misses the translucent orbits.
  // Free under HDR: FXAA's 8-bit output is cheaper to hand on than the float frame.
  viewer.scene.postProcessStages.fxaa.enabled = true;
  viewer.scene.maximumRenderTimeChange = 1 / 30;
  viewer.scene.requestRenderMode = true;
  // Not Cesium's PBR_NEUTRAL default: its black-point term subtracts min(r,g,b)
  // below linear 0.08, so near-black greys turn olive (sRGB (18,17,16) -> (9,7,2)).
  // Measured: mean saturation 0.598 vs ACES 0.260 under luminance 40; ACES costs
  // about 5% luminance on lit surfaces and the same frame time.
  viewer.scene.postProcessStages.tonemapper = Tonemapper.ACES;

  // Otherwise render-on-demand deadlocks: an unfinished geometry primitive clears
  // `clock.canAnimate`, time stops, `maximumRenderTimeChange` requests no frame, and
  // the primitive never finishes. The clock froze on the first ground-track corridor.
  viewer.allowDataSourcesToSuspendAnimation = false;
  updateEntitiesOnRenderedFrames(viewer);

  return viewer;
}

/**
 * Cesium updates every entity in `clock.onTick`, rendered frame or not; under render on
 * demand the update waits for `preRender`, raised only for a rendered frame, with the same
 * time. Starlink idle in Chromium: 5.7 frames rendered a second, the update 225 ms a second.
 * Not while tracking: the tick asks for the tracked entity's bounding sphere, which
 * GeometryVisualizer throws on for an entity it has not updated, stopping the render loop.
 * It asks for the selected entity's too, so `infoBox` and `selectionIndicator` must stay off.
 */
function updateEntitiesOnRenderedFrames(viewer: Viewer): void {
  const { scene, dataSourceDisplay } = viewer;
  const update = dataSourceDisplay.update.bind(dataSourceDisplay);
  let updatePending = false;
  // Its result only suspends the clock, which allowDataSourcesToSuspendAnimation turns off.
  dataSourceDisplay.update = (time) => {
    if (scene.requestRenderMode && !viewer.trackedEntity) {
      updatePending = true;
      return true;
    }
    updatePending = false;
    return update(time);
  };
  scene.preRender.addEventListener((_scene, time) => {
    if (updatePending) {
      updatePending = false;
      update(time);
    }
  });
}

/** A second wrap would replace each of ours with another. */
let installed = false;

/** Install before Viewer creates its DataSourceDisplay. */
function useSatelliteVisualizers(): void {
  if (installed) {
    return;
  }
  installed = true;
  // Typed as taking no arguments in Cesium's declarations.
  const display = DataSourceDisplay as unknown as { defaultVisualizersCallback: DataSourceDisplay.VisualizersCallback };
  const defaults = display.defaultVisualizersCallback;
  display.defaultVisualizersCallback = (scene, cluster, dataSource) =>
    defaults(scene, cluster, dataSource).map((visualizer) => {
      if (visualizer instanceof GeometryVisualizer || visualizer instanceof PolylineVisualizer) {
        return geometryVisualizer(visualizer, dataSource.entities);
      }
      if (visualizer instanceof PathVisualizer) {
        visualizer.destroy();
        return new MapPathVisualizer(scene, dataSource.entities);
      }
      if (visualizer instanceof LabelVisualizer) {
        visualizer.destroy();
        return new ConstantStyleLabelVisualizer(cluster, dataSource.entities);
      }
      if (visualizer instanceof PointVisualizer) {
        visualizer.destroy();
        return new ConstantStylePointVisualizer(cluster, dataSource.entities);
      }
      return visualizer;
    });
}
