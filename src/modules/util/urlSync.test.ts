// What reaches the router's query, given store state. Foreign parameters are
// tested here because only LocationQuery can express a valueless or repeated one.
import { createPinia, setActivePinia } from "pinia";
import { beforeEach, describe, expect, test, vi } from "vitest";
import { createApp } from "vue";
import { createMemoryHistory, createRouter, type Router } from "vue-router";

import { useCesiumStore } from "@/stores/cesium";
import { useSatStore } from "@/stores/sat";

import type { Query } from "./urlCodec";
import piniaUrlSync, { adjustUrlDefault, arrivalParam } from "./urlSync";

/** Writes reach the url through router.push/replace, which are async. */
const flush = async (): Promise<void> => {
  await new Promise((resolve) => setTimeout(resolve, 0));
  await new Promise((resolve) => setTimeout(resolve, 0));
};

async function mount(initial: string, presetDefaults: Query = {}): Promise<{ router: Router }> {
  const router = createRouter({ history: createMemoryHistory(), routes: [{ path: "/", component: {} }] });
  const pinia = createPinia();
  pinia.use(piniaUrlSync(router, Promise.resolve(presetDefaults)));
  createApp({}).use(pinia);
  setActivePinia(pinia);

  await router.replace(initial);
  useSatStore();
  useCesiumStore();
  await router.isReady();
  await flush();
  return { router };
}

beforeEach(() => {
  setActivePinia(createPinia());
});

test("resolving a legacy replay layer preserves the order and history entry", async () => {
  const { router } = await mount("/?imagery=cmr:A,cmr:B&replay=Munich");
  const push = vi.spyOn(router, "push");
  useCesiumStore().replayLayer = "cmr:B";
  await flush();
  expect(router.currentRoute.value.query).toMatchObject({ imagery: "cmr:A,cmr:B", replay: "Munich", replaylayer: "cmr:B" });
  expect(push).not.toHaveBeenCalled();
});

describe("foreign parameters", () => {
  test("a valueless parameter survives a rebuild", async () => {
    const { router } = await mount("/?embed&tags=Weather");
    useSatStore().setActivation({ enabledTags: ["GNSS"] });
    await flush();
    expect("embed" in router.currentRoute.value.query).toBe(true);
    expect(router.currentRoute.value.query.tags).toBe("GNSS");
  });

  test("a repeated parameter keeps every value", async () => {
    const { router } = await mount("/?utm=a&utm=b");
    useSatStore().setActivation({ enabledTags: ["GNSS"] });
    await flush();
    expect(router.currentRoute.value.query.utm).toEqual(["a", "b"]);
  });

  test("an ordinary foreign parameter is untouched", async () => {
    const { router } = await mount("/?utm_source=x");
    useSatStore().setActivation({ enabledTags: ["GNSS"] });
    await flush();
    expect(router.currentRoute.value.query.utm_source).toBe("x");
  });
});

describe("preset defaults", () => {
  test("apply when the url says nothing", async () => {
    const { router } = await mount("/", { tags: "OT", elements: "Point,Orbit", overpass: "swath", layers: "VersaTiles" });
    expect(useSatStore().enabledTags).toEqual(["OT"]);
    expect(useSatStore().enabledComponents).toEqual(["Point", "Orbit"]);
    expect(useSatStore().overpassMode).toBe("swath");
    expect(useCesiumStore().layers).toEqual(["VersaTiles"]);
    expect(router.currentRoute.value.query).toEqual({});
  });

  test("give way to the url, which then states only what differs from them", async () => {
    const { router } = await mount("/?tags=GNSS&overpass=swath", { tags: "OT", overpass: "swath" });
    expect(useSatStore().enabledTags).toEqual(["GNSS"]);
    expect(router.currentRoute.value.query).toEqual({ tags: "GNSS" });

    useSatStore().setActivation({ enabledTags: ["OT"] });
    await flush();
    expect(router.currentRoute.value.query).toEqual({});
  });

  // The defaults are shared with clients whose vocabularies differ.
  test("that this client cannot use are ignored", async () => {
    const { router } = await mount("/", { terrain: "Garbage", someday: "1", tags: "OT" });
    expect(useCesiumStore().terrainProvider).toBe("None");
    expect(useSatStore().enabledTags).toEqual(["OT"]);
    expect(router.currentRoute.value.query).toEqual({});
  });
});

describe("owned parameters", () => {
  test("an invalid value is dropped and the state keeps its default", async () => {
    const { router } = await mount("/?terrain=Garbage");
    expect(useCesiumStore().terrainProvider).toBe("None");
    expect("terrain" in router.currentRoute.value.query).toBe(false);
  });

  // It can be armed for a view mode the url is not asking for.
  test("a surface model that cannot apply here is still carried", async () => {
    const { router } = await mount("/?surface=GooglePhotorealistic");
    expect(useCesiumStore().surfaceModel).toBe("GooglePhotorealistic");
    expect(router.currentRoute.value.query.surface).toBe("GooglePhotorealistic");
  });

  test("an invalid surface model is dropped and the state keeps its default", async () => {
    const { router } = await mount("/?surface=Bogus");
    expect(useCesiumStore().surfaceModel).toBe("None");
    expect("surface" in router.currentRoute.value.query).toBe(false);
  });

  test("state that is not synced never reaches the url", async () => {
    const { router } = await mount("/");
    const before = router.currentRoute.value.fullPath;
    useCesiumStore().pickMode = true;
    useSatStore().catalogRevision += 1;
    await flush();
    expect(router.currentRoute.value.fullPath).toBe(before);
  });
});

describe("the link the page was opened on", () => {
  test("still says what hydration dropped as a default", async () => {
    const { router } = await mount("/?elements=Point,Label");
    expect(router.currentRoute.value.query.elements).toBeUndefined();
    expect(arrivalParam("elements")).toBe("Point,Label");
    expect(arrivalParam("tags")).toBeUndefined();
  });

  // Hydration's own store writes push the url it is still replacing to.
  test("survives the link's own hydration", async () => {
    await mount("/?elements=Point,Label&tags=Starlink&gs=48.1,11.6");
    expect(arrivalParam("elements")).toBe("Point,Label");
  });

  test("is forgotten once a change is pushed", async () => {
    await mount("/?elements=Point,Label");
    useSatStore().enabledComponents = ["Point"];
    await flush();
    expect(arrivalParam("elements")).toBeUndefined();
  });
});

describe("an adjusted default", () => {
  const withoutLabel = (components: unknown): unknown => (components as string[]).filter((component) => component !== "Label");

  test("puts a value equal to the route default into the url, and takes it out again", async () => {
    const { router } = await mount("/");
    adjustUrlDefault("sat", "enabledComponents", withoutLabel);
    await flush();
    expect(router.currentRoute.value.query.elements).toBe("Point,Label");

    adjustUrlDefault("sat", "enabledComponents", undefined);
    await flush();
    expect(router.currentRoute.value.query.elements).toBeUndefined();
  });
});
