---
status: accepted
---

# A native iOS app, drawn with our own Metal renderer

The iOS app is a SwiftUI shell around one `WKWebView` that loads satvis.space. Its
only native feature is scheduling pass notifications. Everything a user touches is
the web page, so it looks and behaves like a web page in a frame.

## Decision

**The native app replaces the WebView app in place.** It keeps the bundle id
`org.frcy.app.satvis` and the App Store listing, so current users get it as an
update. The last WebView commit is tagged; a hotfix to it branches from that tag.
A second target beside the WebView app was rejected: to install both on one device
it needs its own bundle id, scheme and Xcode Cloud workflow, and all that protects
245 lines of Swift.

**It offers the same core features as the web app, without a web view.** iPhone and
iPad, iOS 26 and later, SwiftUI throughout. It reads the same worker endpoints as
the web app.

**The globe is our own Metal renderer.** It must draw from an eye height of 2 m
above terrain out past GEO, against a star background:

- Positions are relative to the eye (Cesium's high/low split). Float32 resolves
  about 0.5 m at the Earth's radius, which jitters visibly near the ground.
- Depth is reversed-Z in a float buffer with no far plane, so that a 1 m near
  plane and stars at infinity share one depth buffer. It does what a logarithmic
  depth would, without writing depth from the fragment shader.
- Satellites are instanced points. Orbits are screen-space polylines. Labels are
  rendered once per name with CoreText and drawn as billboards.
- The atmosphere is Cesium's ground and sky atmosphere, ported from GLSL to Metal.
  The ported files carry Cesium's Apache 2.0 notice, with its licence beside them.
  The sun lights the day side; the star background is satvis's own DeepStar1K
  or DeepStar2K sky box (NASA SVS Deep Star Maps 2020), as the Map panel
  chooses, fetched from satvis.space and kept on disk rather than copied into
  the repository a second time. The 2K map is fetched only once chosen: its
  faces are 6.4 MB to download, against 1.3 MB, and its mipmapped cube is
  129 MiB of the device's memory, against 32 MiB. The Tycho map CesiumJS ships,
  the web app's default, is not drawn; the app draws DeepStar1K for it.

SwiftUI draws all the controls over the `MTKView`.

**The globe has offline imagery, streamed imagery and terrain.**

- Natural Earth's level 2 ships in the app, so the first launch works with no
  network: the web app's committed tiles, copied in by the app target, not a
  second copy. Its finer levels, 3 to 5, stream from the site as the web app's do,
  and are kept once fetched, 17 MB for the whole pyramid, so that a place seen
  once shows offline. Bundling them was rejected: the same bytes, but every
  install pays for all of them.
- VersaTiles satellite and NASA Black Marble stream as the user zooms. The
  surface is a quadtree of geographic tiles, as CesiumJS's, and each tile's
  texture is baked from the base map's tiles: VersaTiles's Web Mercator ones
  reprojected on the way, Black Marble's (GIBS's geographic WMS, as the web app
  asks it) and Natural Earth's copied. A tile still loading is stood in for by the
  nearest ancestor that has loaded, so the globe never waits on the network.
- The geostationary mosaic (ADR 0022) streams the same way, its tiles byte ranges
  of the clock's hourly COG.
- Re:Earth terrain (quantized-mesh, geographic grid, levels 0–14, CC BY 4.0) is a
  toggle and is off by default, as on the web. The sky view turns it on, for the
  horizon and the eye height. The surface is refined by device pixels, for sharp
  imagery, but each tile takes its heights from a terrain tile log₂(screen scale)
  levels coarser: the one CesiumJS would pick, since it measures in CSS pixels.
  Asking for terrain at the surface's own level was nine times the web app's
  requests on a 3× screen, and Re:Earth, a free service, answered with 429s. A
  terrain tile that fails is stood in for by its nearest loaded ancestor, and
  tried again a minute later.

**The free camera is CesiumJS's, with the web app's defaults.** It tilts about the
ground under the view's centre, from straight down to the horizon: two fingers
dragged up or down on a touch screen, a middle drag or a Control-drag on a Mac,
where a right drag zooms. It comes down to a metre over the ground, CesiumJS's
`minimumZoomDistance`, and is lifted out of it as CesiumJS's collision detection
lifts its camera, with the terrain on or off. A pinch closes in by a share of the
distance to that ground, so it slows as the ground comes near.
Untilted, it looks at the Earth's centre, as the first camera did; that one
stopped 100 km up, so terrain and close imagery showed only from the sky view or
a followed station. CesiumJS's inertia, its zoom towards the cursor and its pan
that holds the point grabbed under the pointer were not ported: the native camera
zooms and tilts about the view's centre and pans the ground there.

A tilted view asks Re:Earth for fewer terrain tiles than the web app's in the
same view, so the requests are neither capped nor thinned further. Counted over
the Bernese Oberland on an iPhone's screen until each settled, native against
web: 65 against 105 from 5 km at 20° below the horizon, 62 against 106 at 5°,
52 against 72 from 30 km at 10°, and 50 against 44 straight down. CesiumJS's
fog, which the web app leaves on, coarsens the far tiles by their distance; taken
into the native selection it saved only 5 to 13 % more, and was dropped.

**A ground-track swath is drawn into an overlay texture.** The globe shader samples
a cube map around the Earth's centre, six faces of 2048 texels, about 5 km per
texel, so the swath follows terrain at no extra cost, and the cost does not grow
with the satellite count. A cube rather than an equirectangular texture: that
one would need its corridors split at the antimeridian and would pinch them at
the poles, which every polar orbit crosses; a cube face keeps great circles
straight. Edges get soft when zoomed in close. That is acceptable for swaths
100 km wide or more.

**Propagation reproduces the web's results.**

- SGP4 is Vallado's C++ reference code in a SwiftPM target. satellite.js is a port
  of the same code, so the two apps agree to within a metre.
- Each sampled trajectory keeps the web's grid, anchored to its element-set epoch.
  Background tasks fill its window, and the vertex shader interpolates between the
  samples every frame. No per-satellite work happens on the CPU per frame.
- The pseudo-fixed frame is the same: GMST, with UT1 taken as UTC.

**Tags and presets come from the worker.** On the web they were hard-coded in
`src/config/presets.ts`. A copy in Swift would need an App Store release for every
new plugin group. So:

- Tags are defined on each group in the YAML config.
- Presets are defined in the YAML config, with their defaults written in the URL
  parameter vocabulary (ADR 0001). Each client decodes them with its own URL codec
  and drops the values it does not know.
- `/api/groups.json` serves both. The web app reads them from there too, so the
  config exists once.
- The `ot` preset moves into the plugin that supplies its groups.

**The app works offline.** Each group is kept on disk with its ETag. The app checks
for new data on launch, on return to the foreground, and in `BGAppRefreshTask`,
which keeps pass notifications correct. No catalog ships in the app: one would be
weeks out of date for most installs and replaced by the first answer anyway, so a
first launch offline shows none until the worker answers once.

**Links are the shared state, as on the web.** The URL codec is ported. Share
produces a satvis.space link, and a universal link with state opens in the app.
`/ot` selects the OT preset; the app has no preset picker. A plain `satvis.space/`
still opens the website. Ground stations are kept on the device, and synced
nowhere: iCloud key-value sync was tried and dropped, as it added little and
another processor to the privacy policy. That makes a link's stations different
from the web's:

- A link's stations are shown with its view and saved only when the user says so,
  so that opening a link never edits the user's own list.
- A shared link carries the selected station and those a link brought, not every
  saved one, which are often where the user lives.
- The app keeps its view as a link and reopens on it, but live: a clock found
  paused hours later reads as broken.

A link the app writes says what the web app's would, though the app draws less: the
layers it does not draw (overlays, opacities, the OSM and ArcGIS base maps, for
which it draws the preset's) and the parameters it does not honour go back out as
they came. The frame rate is the link's `framerate`, as the pixel ratio is its
`pixelratio`: kept on the device at first, as the web app had no frame rate then, it
moved into links once the web's Graphics panel had one, so a shared view keeps it
and the device keeps it with its kept view.

Undo and Redo are the web app's Back and Forward. Each change to what a link carries
but the clock is a step, kept by the system's undo manager, so that Edit > Undo,
⌘Z, a shake and a three-finger swipe take it back, each where its platform has it.
Taking a step back opens its link, so its stations come back as visits, never saved.
Keeping the steps in a stack of the app's own was the alternative, with the undo
manager only to trigger them: two histories to keep in step, for nothing the undo
manager's lacks, as it caps them (50, a browser tab's) and names them for its menu.

**The sky view is the web's (ADR 0003, 0004), with two native differences.**
Compass aiming reads CoreMotion's attitude, referenced to true north where the
location is known and to magnetic north where it is not: either way a measured
heading, so the web's "hold the phone flat to set north" step has no
counterpart. And `scene` names only the views the app has, `3D`, `2D` and `Sky`:
a `Columbus` link opens on the globe and drops the parameter, as a link naming a
layer the app lacks does. The sky view stands on the Map panel's terrain,
and a panel entering it turns the terrain on, as on the web (ADR 0003). It first
stood on Re:Earth's terrain whatever the menu said, which showed mountains the
user had turned off in the sky view.

**2D is the web's flat map, drawn by the same renderer.** CesiumJS's SCENE2D in
its geographic projection: the map repeats east and west, the satellites, their
names, paths, swaths, stations and models are placed where Cesium's 2D places
them, and the sun shades it, but no stars, atmosphere or sensor cones are drawn,
as on the web. Each pass has a 2D vertex function beside its 3D one, so the 3D
shaders and their cost are untouched, and a line's segments are each drawn whole
from one copy of the map, so none is stretched across it at the antimeridian.
Switching keeps the place in sight and crossfades, as the renderer keeps the last
frame of the other projection for a third of a second; reduced motion cuts.
CesiumJS's two-second morph, the globe unrolling into the map, was not ported:
every vertex function would need both placements and a camera between
perspective and orthographic, for an effect seen for two seconds. Nor its 2D
zoom, which lets the map shrink to a stamp: the map stops at its whole width
across the view. The sky view is drawn in 3D and goes back to 2D, as the web's
does (ADR 0003).

**Usage is counted in the web app's PostHog project**, as PostHog advises for
one product on several platforms, told apart by `platform: ios` and PostHog's own
`$lib`. A view is a `$pageview` of its link, so the insights that count users per
url parameter count the app too. Project settings reach every platform, so the
app turns off in its own code what it must not collect, whatever the project
says: person profiles, screen and element autocapture, replay, surveys and push
capture. Only a release build on satvis.space reports, as only satvis.space does
on the web; a TestFlight build says so (`distribution`), and the user can switch
it off.

## What the native app leaves out

- Cesium World Terrain and MapTiler terrain
- Surface models: OSM Buildings and Google Photorealistic (ADR 0005)
- The Columbus view mode
- The Nexrad overlay and the debug tile grid
- The OSM and ArcGIS basemaps. The OSMF tile policy forbids an app that
  depends on `tile.openstreetmap.org`, and Esri's terms for published apps were
  not worth checking for a second satellite basemap.
- MSAA and the scene effects in the Graphics panel, WebVR and the embed mode
- The Graphics panel's "Render only on change": the app always renders only
  on a change, except while the FPS overlay or the benchmark measures
  (`GraphicsPanel.swift`)
- The Tycho star map

These come later: a Live Activity for a pass. The 2D view mode, once among them,
is drawn now (above). The camera passthrough in the sky view, once
among them, is ADR 0013.

3D models are drawn from the web app's own files rather than a converted copy,
so `data/models` stays the one place a model is built. GLTFKit2, the plan here
at first, was not used: it would still have needed Draco, which every model is
compressed with, and its scene objects would have been converted again for the
Metal renderer, which needs only meshes, materials and textures. A small GLB
reader does that, with Draco from the prebuilt DracoSwift package. They are lit
by the sun alone, not by Cesium's physically based lighting: at the 20 to 72
points they are mostly drawn at, the difference does not show.

## Release

Each milestone ships to TestFlight. **The App Store release waits for the sky
view.** The update replaces the WebView app for every current user, and an
earlier release would take the sky view away from them.

| Milestone | Contents                                                                                                                                                                                                                                                          |
| --------- | ----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| M0a       | Shared config: tags and presets in YAML and in `/api/groups.json`, the web app reads them, an ETag on the index. Merged on its own.                                                                                                                               |
| M0b       | Foundation: tag and remove the WebView app, `ios/SatvisKit`, SGP4 and the parity fixtures, the data client and cache, CI.                                                                                                                                         |
| M1        | First light: the globe, satellites as points, live time.                                                                                                                                                                                                          |
| M2        | Explore: browser and search, selection, info panel, labels, orbit and orbit track, tracked satellite, clock deck.                                                                                                                                                 |
| M3        | Passes: ground stations, both overpass modes, the passes tab, notifications, the ground station link.                                                                                                                                                             |
| M4        | Map: streamed imagery, terrain, ground track, sensor cone, attribution.                                                                                                                                                                                           |
| M5        | Links: URL codec, share, universal links, `/ot`, state restoration, PostHog. The App Store screenshots of the about page's three featured views, taken natively by link (the WebView app's `testScreenshot*` tests, dropped with it).                             |
| M6        | Sky view, aimed with CoreMotion's attitude. An acknowledgements screen with the licences and credits the app owes: CesiumJS (Apache 2.0, with its third-party notices), Vallado's SGP4, Natural Earth, and NASA SVS for the star map. Then the App Store release. |

## Code and checks

The app target contains the views, their models, and the session that holds what
is selected and ties them together. Everything else is in the local package
`ios/SatvisKit`:

- `SGP4`: the C++ code
- `SatvisCore`: parsing, the catalog, passes, the URL codec, metadata
- `SatvisData`: the worker client and its cache
- `SatvisRender`: Metal

`swift test` runs on macOS without a simulator.

**Parity fixtures** are the outputs of the web app's own code for a fixed set of
element sets: satellite.js positions, `PassPredictor` passes, `urlCodec` round
trips and `orbitFacts`. A Node script writes them. The Swift tests compare against
them: a position must agree to within 1 m, and a pass start or end to within 1 s.

A GitHub Actions job on GitHub's `xcode-27` image runs the package tests and regenerates the
fixtures. It fails if the fixtures changed, so a change to the web's propagation
cannot break parity unnoticed. It also lints the Swift sources and builds the app
and its UI tests. Xcode Cloud builds the app, runs its UI tests against a worker
that does not answer, on a fixed test catalog only Debug builds carry, and
uploads to TestFlight.

## Alternatives rejected

- **Keep the WebView and improve the shell.** Native controls around a Cesium
  canvas still leave the globe, the gestures and every panel a web page.
- **RealityKit.** It has picking, PBR and USDZ loading, but no line primitive:
  every orbit would be a ribbon mesh rebuilt each frame to face the camera. It
  also gives no control of depth precision.
- **SceneKit.** Soft-deprecated since WWDC25.
- **cesium-native.** It selects 3D Tiles and terrain tiles, but has no Metal
  backend, so the renderer would still be ours, and so would the integration.
- **MapKit's 3D globe.** It cannot place an object in space, so it cannot draw an
  orbit.
- **satellite.js in JavaScriptCore.** No web view, but still JavaScript across a
  bridge in the propagation hot path. The C++ reference gives the same results
  natively.
- **SGP4 per satellite per frame.** An estimated 4 ms a frame for 12,000 satellites on
  worker threads. Simpler than the grid, but the cost is battery, all the time.
- **Shadow-volume classification for swaths** (what Cesium does). Sharp at any
  zoom, but complex and expensive with many satellites.
- **Presets read at build time** from the generated config. Startup would not
  change, but a checkout without the private plugins would build a web app
  whose presets disagree with the production API that `pnpm dev` talks to.
- **Full parity before the first release.** No feedback until the end, for a
  rewrite of about 23,000 lines.
