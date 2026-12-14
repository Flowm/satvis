import { Ion } from "@cesium/engine";
import ui from "@nuxt/ui/vue-plugin";
import { createPinia } from "pinia";
import { createApp } from "vue";

import { recordOpenedLink } from "@/composables/useBookmarks";
import { controllerKey } from "@/composables/useController";
import { usePWAUpdate } from "@/composables/usePWAUpdate";
import { ionAccessToken } from "@/config/ion";
import { resolvePreset, updateMetadata } from "@/config/presets";
import { CesiumController } from "@/modules/CesiumController";
import { createViewer } from "@/modules/createViewer";
import { startSceneSync } from "@/modules/sceneSync";
import { cancelTrackingRequest } from "@/modules/trackFlight";
import piniaUrlSync from "@/modules/util/urlSync";

import App from "./App.vue";
import { router } from "./router";

declare global {
  interface Window {
    /** A console handle for debugging only; the app uses `provide`/`inject` (composables/useController). */
    cc?: CesiumController;
  }
}

// Before the viewer: every ion asset resolves through this token (src/config/ion.ts).
Ion.defaultAccessToken = ionAccessToken;

const app = createApp(App);
const viewer = createViewer("cesiumContainer");
const cc = new CesiumController(viewer);
app.provide(controllerKey, cc);
window.cc = cc;

// Frames for a page the browser presents none in, such as an automated pane.
if (new URLSearchParams(window.location.search).has("framems")) {
  void import("@/modules/benchmark/framePump").then(({ installFramePumpIfRequested }) => installFramePumpIfRequested(viewer, window.location.search, () => cc.renderLoop.stop()));
}

const preset = resolvePreset();
/** The url sync waits for this: the url only states what differs from the preset. */
const presetDefaults = preset.then(({ defaults }) => defaults);
void preset.then((resolved) => {
  updateMetadata(resolved);
  // Only groups the activation needs are fetched.
  void cc.sats.loadElementSets(resolved.elements);
});

const pinia = createPinia();
pinia.use(piniaUrlSync(router, presetDefaults));
app.use(pinia);

// Not a component: it must outlive every panel and not depend on mount order.
startSceneSync(cc);

// Back and Forward can restore the same empty track while the camera is still flying.
// The router's history listener skips the app's own pushes and clock updates.
router.options.history.listen((to) => {
  const { track } = router.resolve(to).query;
  const name = Array.isArray(track) ? track[0] : track;
  cancelTrackingRequest(viewer, name ? cc.sats.getSatellite(name) : undefined);
});
app.use(router);

void recordOpenedLink(cc, router);

app.use(ui);

app.mount("#app");

usePWAUpdate({ autoUpdate: true });

/**
 * The index.html loading screen is removed, not hidden, or the document keeps a second <h1>.
 * Its notes live here because index.html carries no comments. #shell sits outside #app
 * because `[v-cloak]` hides #app, and its /about link is the only one a crawler that
 * skips this bundle can find.
 */
const shell = document.getElementById("shell");
if (shell) {
  shell.classList.add("is-done");
  // The timer covers reduced motion and background tabs, where transitionend never fires.
  shell.addEventListener("transitionend", () => shell.remove(), { once: true });
  setTimeout(() => shell.remove(), 1000);
}
