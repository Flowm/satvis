import posthogClient from "posthog-js/dist/module.full.no-external";

import { sanitizePostHogEvent } from "@/modules/util/posthogPrivacy";

function startPostHog() {
  const projectKey = import.meta.env.VITE_POSTHOG_KEY;
  // No window in vitest's node environment, which imports this module through CesiumController.
  if (!projectKey || typeof window === "undefined" || window.location.origin !== "https://satvis.space") {
    return undefined;
  }

  let pageHiding = false;
  window.addEventListener("pagehide", () => {
    pageHiding = true;
  });
  window.addEventListener("pageshow", () => {
    pageHiding = false;
  });

  posthogClient.init(projectKey, {
    api_host: import.meta.env.VITE_POSTHOG_API_HOST || "https://eu.i.posthog.com",
    ui_host: import.meta.env.VITE_POSTHOG_UI_HOST || "https://eu.posthog.com",
    before_send: (event) => {
      if (!event) {
        return null;
      }
      // Firefox refuses vue-router's scroll-saving `replaceState` on `pagehide` in a frame its
      // parent reloads. Nothing breaks, but dashboards reloading satvis every 5 minutes made it
      // 98% of all exceptions. Only while hiding: otherwise the same error means blocked storage.
      if (pageHiding && event.event === "$exception") {
        const exceptions = event.properties.$exception_list as { type?: string; value?: string }[] | undefined;
        if (exceptions?.length && exceptions.every((e) => e.type === "DOMException" && e.value?.startsWith("SecurityError"))) {
          return null;
        }
      }
      return sanitizePostHogEvent(event);
    },
    cookieless_mode: "always",
    defaults: "2026-01-30",
  });
  posthogClient.register({ build_date: __BUILD_DATE__, build_sha: __BUILD_SHA__ });
  return posthogClient;
}

const client = startPostHog();

/** Passes calls on to PostHog, or drops them while analytics is off: the client logs an error when used before `init`. */
export function usePostHog() {
  return {
    enabled: client !== undefined,
    capture: (...args: Parameters<typeof posthogClient.capture>) => client?.capture(...args),
    captureException: (...args: Parameters<typeof posthogClient.captureException>) => client?.captureException(...args),
  };
}
