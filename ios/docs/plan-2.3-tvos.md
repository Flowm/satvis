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
- [x] The benchmark on the 3rd generation (A15): 60 fps at 4K, but for every active orbit.
- [ ] The same on the 2nd (A12), left at 1080p, and the 4th (A19), at 4K.
- [ ] Memory on the 2nd generation's 3 GB: the sky with all active satellites came to
      1.04 GB on the 3rd at 4K, 0.68 at 1080p.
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
