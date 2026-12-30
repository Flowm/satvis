# satvis 2.3: Apple TV — plan

Written 2026-12-30, on top of the research in
[research-2.2-macos-tvos.md](research-2.2-macos-tvos.md). ADR 0025 has the decisions and
what they beat; this is the work, what is left of it, and what is still to decide.

## Scope of 2.3

The globe with live satellites, driven by the remote; the featured bookmarks as Scenes;
groups, a satellite's card and the search; ground stations and their passes, with the
replay of one; the sky view; the flat map; what the satellites show; the clock.

## 1. The app — done

- [x] SatvisKit builds for tvOS 27, and keeps its files in Caches there.
- [x] Target, scheme, settings, layered icon and Top Shelf image
      (`scripts/tv-icon.swift` makes them from the iPhone's icon).
- [x] Remote input over the globe: `RemoteGlobeView`, eased by `RemoteMotion`.
- [x] Menu bar, panels, card, sky view, search, links as codes.
- [x] Resolution by the device, or chosen in View; the performance panel and the benchmark.
- [x] UI tests by the remote's buttons (`make test-tv`), and the TV build in `make check`.

## 2. On an Apple TV — next, needs the hardware

The simulator has no touch surface and the Mac's GPU, so these decide whether it ships:

- [ ] Swipes: the gain (`swipeGain`), the run-on, and a swipe not taken for a press.
- [ ] The ring's zoom and turn rates; the hold of Select; an older remote's Menu button.
- [ ] The benchmark (View → Benchmark) at 1080p, 1440p and 4K on each generation at hand,
      and `TVResolution.automatic` set by it: 1080p, 1440p and 4K for the A12, A15 and A19
      are estimates from the iPad mini's figures.
- [ ] Where 4K is too slow, the sharper ways to less: MetalFX's spatial scaler (tvOS 27.2),
      or 4K only while the camera is still.
- [ ] Memory on its 3 GB: terrain and all active satellites, for an hour.
- [ ] That the ground stations stay after the system empties Caches.
- [ ] Whether tvOS places a TV near enough for passes (`Use my location`).
- [ ] The screensaver over a running globe: left to the system for now.

## 3. The Store

- [ ] Add tvOS to the app in App Store Connect, and an Xcode Cloud archive workflow.
- [ ] `PLATFORM=tvos` in the listing scripts, and `metadata/tvos/2.3/`.
- [ ] Screenshots at 3840 × 2160 from the UI tests.
- [ ] The privacy policy and satvis.space name Apple TV.
- [ ] TestFlight, then all three platforms' 2.3 together.

## 4. If time allows, else 2.4

- A Top Shelf extension with the featured scenes, each opening its link.
- Ambient mode: a tour of the scenes while nobody touches the remote.
- The instrument imagery, which has no panel on the TV yet.
- Stations by a city's name; a game controller.

## To decide

1. **The user's own bookmarks on the TV** need iCloud, which ADR 0009 decided against.
   Without it the TV shows the featured scenes alone.
2. **Is a location picked under the reticle enough** for 2.3, beside the TV's own?
