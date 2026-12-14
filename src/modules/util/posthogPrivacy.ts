interface PropertyBag {
  [key: string]: unknown;
}

interface PostHogEventLike {
  properties: PropertyBag;
  $set?: PropertyBag;
  $set_once?: PropertyBag;
}

const GROUND_STATION_PARAMETER = /([?&]gs=)([^&#]*)/g;
const DECIMAL_NUMBER = /([+-]?)(\d*)\.\d+/g;

function stripDecimalPlaces(_decimal: string, sign: string, integer: string): string {
  return `${sign}${integer || "0"}`;
}

function sanitizeGroundStationParameter(_match: string, prefix: string, value: string): string {
  return `${prefix}${value.replace(DECIMAL_NUMBER, stripDecimalPlaces)}`;
}

/** Truncates station coordinates to whole degrees and redacts replay labels, which can also contain coordinates. */
export function sanitizePostHogUrl(url: string): string {
  return url.replace(GROUND_STATION_PARAMETER, sanitizeGroundStationParameter).replace(/([?&]replay=)[^&#]*/g, "$1redacted");
}

function sanitizePropertyBag(bag: PropertyBag | undefined): void {
  if (!bag) {
    return;
  }
  for (const [key, value] of Object.entries(bag)) {
    if (typeof value === "string") {
      bag[key] = sanitizePostHogUrl(value);
    }
  }
}

/** PostHog `before_send` hook: limits station locations to whole degrees in every property. */
export function sanitizePostHogEvent<T extends PostHogEventLike>(event: T): T {
  sanitizePropertyBag(event.properties);
  sanitizePropertyBag(event.$set);
  sanitizePropertyBag(event.$set_once);
  return event;
}
