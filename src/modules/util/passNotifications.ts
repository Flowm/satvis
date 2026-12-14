import type { Pass } from "@/modules/PassPredictor";

/** For installations of the former iOS wrapper. */
interface NotificationBridge {
  postMessage(content: { date: number; delay: number; message: string }, origin: string): void;
}

type Schedule = (time: number, message: string) => void;

async function scheduler(): Promise<Schedule | undefined> {
  const bridge = (window as Window & { webkit?: { messageHandlers?: { iosNotify?: NotificationBridge } } }).webkit?.messageHandlers?.iosNotify;
  if (typeof bridge?.postMessage === "function") {
    return (time, message) => bridge.postMessage({ date: time / 1000, delay: (time - Date.now()) / 1000, message }, window.location.origin);
  }
  if (!("Notification" in window) || !navigator.serviceWorker) return undefined;
  const permission = Notification.permission === "default" ? await Notification.requestPermission() : Notification.permission;
  if (permission !== "granted") return undefined;
  const registration = await navigator.serviceWorker.getRegistration();
  if (!registration?.active || !registration.showNotification) return undefined;
  return (time, message) => {
    setTimeout(() => {
      void registration.showNotification(message).catch((error) => console.warn("Pass notification failed", error));
    }, time - Date.now());
  };
}

/** One per page, so repeated requests in different panels share the reminders. */
const scheduled = new Map<string, number[]>();

/** Returns the number of newly scheduled passes, or undefined when notifications are unavailable. */
export async function notifyPasses(passes: readonly Pass[], aheadMin = 5): Promise<number | undefined> {
  const now = Date.now();
  // Browsers fire a timer beyond the signed 32-bit limit immediately.
  const upcoming = passes.filter(({ start }) => start > now && start - now <= 2_147_483_647);
  if (!upcoming.length) return 0;
  let schedule: Schedule | undefined;
  try {
    schedule = await scheduler();
  } catch (error) {
    console.warn("Pass notifications unavailable", error);
  }
  if (!schedule) return undefined;
  const ready = Date.now();
  for (const [key, times] of scheduled) {
    const future = times.filter((time) => time > ready);
    if (future.length) scheduled.set(key, future);
    else scheduled.delete(key);
  }
  let count = 0;
  for (const { start, name, groundStationName } of upcoming) {
    const key = JSON.stringify([name, groundStationName]);
    const times = scheduled.get(key) ?? [];
    if (start <= ready || times.some((time) => Math.abs(time - start) < 10_000)) continue;
    const ahead = start - aheadMin * 60_000;
    if (ahead > ready) schedule(ahead, `${name} pass in ${aheadMin} minutes`);
    schedule(start, `${name} pass starting now`);
    times.push(start);
    scheduled.set(key, times);
    count += 1;
  }
  return count;
}
