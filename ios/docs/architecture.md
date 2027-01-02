# Architecture — iOS app

The app part by part: where each part lives, why it is built so, and what has to
change with it. `../AGENTS.md` has the module map and how to build and test.

## App target

`SatvisApp.swift` creates the session and hosts the platform scenes.
`ContentView.swift` places the globe, sheets, overlays and clock deck.
`Panels/` holds the menu, window state, shared styles and controls.
The individual panels live with the views and models for their features in
`About/`, `Benchmark/`, `Bookmarks/`, `Clock/`, `Globe/`, `Graphics/`,
`Imagery/`, `Passes/`, `Satellites/` and `Sky/`. Keep platform-only sources in
`iOS/` and `macOS/` so the target's source exclusions still apply.

`Session.swift` coordinates launch, links, focus and model observation.
`Session+Undo.swift` keeps each change to the view as an undo step,
`Bookmarks/Session+Bookmarks.swift` handles the scenes and their pictures,
`Passes/Session+Passes.swift` refreshes predictions and station links, and
`Globe/GlobeResources.swift` supplies the renderer's tile and model loaders.

## The globe's surface

- The globe's surface is a quadtree of geographic tiles (`Surface`), each with
  a texture baked from the base map (`Imagery.swift`), as ADR 0009 has it.
  Natural Earth's level 2 is under every tile: the app target's "Copy Natural
  Earth" phase copies it from the web app's `data/imagery` rather than keeping a
  second copy. Tiles come through `TileFetcher`'s cache in Caches, which the
  system may purge; Natural Earth's levels 3 to 5 are kept for good instead
  (`KeptTiles`). A whole frame's tile, one to the minute or a day two days on, is
  cached though GIBS says `no-store` of every tile: it no longer changes.
- Terrain (`Terrain.swift`) is Re:Earth's quantized mesh, decoded and kept per
  terrain tile (`TerrainTiles`); a surface tile's grid is laid over the terrain
  tile log₂(screen scale) levels coarser, since the surface is refined in device
  pixels where CesiumJS counts CSS pixels: the level the web app would ask for,
  so the app asks Re:Earth no more than the web app does. ADR 0009 has why. iOS's
  memory warning drops what the last frame does not use
  (`GlobeRenderer.trimMemory`), about 175 MB after the sky view. The cameras that
  reach the ground keep the eye over it: the sky view's stands on the finest terrain
  loaded, and the free one and the one following something are lifted out of it,
  as CesiumJS's collision detection lifts its camera (`OrbitCamera.keepAboveGround`,
  `TrackingCamera.keepAboveGround`): a followed station stands on the ellipsoid,
  inside any mountain, and terrain loads under a free camera a metre over the
  ellipsoid.
- The credits are About's Acknowledgements (`AcknowledgementsView`), the map's
  from `Credit.map`. Only OpenStreetMap wants its name in sight of the map, and
  of the maps only the terrain uses its data: `OpenStreetMapCredit` shows it on
  the clock deck for five seconds from when the terrain is drawn. The terrain's
  sources are copied from Re:Earth's `layer.json`, which CesiumJS reads at run
  time; check them against it when the terrain changes.

- Instrument imagery (ADR 0020) is laid over the base map in the same bake, each
  layer's tiles from its own source (`ImageryOverlay`), the last drawn on top, and
  keeps its last frame's tiles until the new frame's arrive, and the tiles the
  whole globe is drawn from, past the budget, to stand in on the way out of a
  zoom. A tile still loading that no tile in view asks for at its level is
  cancelled, base map and overlays alike, and while the view zooms nothing new is
  asked for until it settles, 0.15 s after. A frame still loading is finished, for
  up to 20 s, before the newest one asked for meanwhile, so a clock faster than
  the service skips frames, as on the web. `InstrumentImagery` in the app target
  finds each drawn layer among the loaded records and, once its service has
  listed its frames, moves it to the clock's frame once a second.
- The geostationary mosaic (ADR 0022) is instrument imagery, the `georing`
  provider's composite, an overlay in the drawn order like any other layer, so a
  new hour keeps the last one's tiles as an instrument's frame does.
  `Mosaic.swift` reads a frame's COG header and
  tile indexes in one or two ranged requests, and each tile is a byte range of the file
  (`ImagerySource.range`), one the file leaves out drawing nothing. `TileFetcher`
  takes a ranged answer only as 206, and caches it under the url with the range
  as its fragment, as URLCache keys by url alone. `GeoMosaic` in the app target
  follows the clock through the STAC collection's Slots while the layer is drawn,
  and makes the Imagery tab's picture of it from the newest Slot's tiles
  (`MosaicFrame.preview`), as it has no WMS.
- A granule layer (ADR 0023) has no tiles of its own: `GranuleService` in the app
  target lists its granules from CMR or EUMETSAT's Data Store, asks whether its
  pictures' provider has each one's pixels, and cuts each granule's picture from
  a WMS frame, in plate carrée or polar stereographic, with black made clear.
  `GranuleImagery` keeps the day granules of the 50 minutes behind the clock and
  hands them to the renderer, which fills each in behind its satellite's scan
  line and outlines it once passed. Unlike the web app, which draws a passed GIBS
  granule from its WMTS tiles, every granule keeps its picture, at most 1,024
  pixels across. The words on its card and Map panel buttons (ADR 0024) come from
  `SatelliteDetails.imageryWords`, held to the web app by the parity fixtures.
- An overpass replay (`OverpassReplayModel`, kept in links as `replay`) is the
  layer on and a station: the replay bar steps through the overpasses the Passes
  table recorded (`RecordedOverpasses`), and the timeline shades the layer's own
  sensed overpasses a day either side of the clock.

## Rendering

- `SatvisRender`'s shaders are `Shaders/*.msl`, compiled at run time by
  `ShaderLibrary` off the main thread, so neither the build nor CI needs Xcode's
  separately downloaded Metal toolchain. `RendererTests` compiles them on macOS,
  which is where a shader error shows. The atmosphere, lighting and tone mapping
  are CesiumJS's, ported, with the web app's defaults: a ported file keeps
  Cesium's Apache 2.0 notice and says what changed, and `LICENSE.CesiumJS.md`
  stays beside them, verbatim.
- `GlobeRenderer` is the MTKView's delegate and all the app calls; each frame it
  takes the pose from `CameraRig`, asks `FramePacer` whether to draw, times,
  begins and commits it in `FrameLoop`, places the models with `ModelPlacer`,
  and encodes it with `ScenePass`, the 2D map too, from `ScenePipelines`.
- The renderer works in the Earth-fixed frame in metres, relative to the eye,
  with reversed-Z depth and no far plane. Satellites are placed by high/low
  float pairs, in vertex functions compiled with safe math, which fast math
  could regroup; the globe's tiles are drawn relative to their centres, offset
  from the eye in double precision on the CPU. Which other functions take fast
  math, and what safe math cost, is `ShaderLibrary`'s. An iPad mini's GPU cost
  for the orbits followed the vertices it sorted into tiles, not the pixels:
  drawing those behind the Earth with no width took it from 57 to 33 ms a frame
  with every active satellite's orbit, where cheaper pixels saved 4, and past
  1,000 satellites a near-circular orbit's line steps over samples
  (`lineStride`). The ground tracks and sensor cones are `Footprints.swift` and
  `Shaders/Footprints.msl`, the tracks drawn into a cube map the globe samples
  (ADR 0009).
- 3D models are the web app's own files, fetched from the site's
  `/data/models/` by the `model` a record carries (`SatelliteModel`) and cached
  as the tiles are; `ModelAsset` reads only the parts of glTF that `data/models`
  uses, with Draco behind `DracoBridge`. Their size on screen, the point and
  label around a model, which copy is drawn (`ModelLevel`, ADR 0007) and the
  tracking distance follow the web app's `componentKinds.ts` and its `ModelSize`
  class; the info panel's close-up (`ModelCloseUp`) follows its
  `ModelCloseUp.ts`. A model both draw is on the GPU once
  (`PreparedModel.shared`).
- The star maps are the web app's `DeepStar1K` and `DeepStar2K`, the Map
  panel's choice (`StarMap`, `StarMapName`), fetched from the site and kept like
  the GP data (`GroupRepository.starMap`), not shipped: `data/starmap/` is built
  with Docker by `pnpm update-starmap` and not committed, so the app target has
  none to copy in as it does Natural Earth. The 2K map's cube texture,
  mipmapped, is 129 MiB of GPU memory where the 1K one's is 32.
- A frame the GPU fails is logged (category `gpu`) and reported once per
  `MTLCommandBufferError` code as a PostHog exception
  (`GlobeRenderer.onGPUFault`): after one, iOS refuses the app's later frames
  and files no crash report.

## Session, links and gestures

- `Session`, owned by `SatvisApp`, is one open globe: the models, what is
  selected, followed and stood on and what a tap does (`Focus`, in SatvisCore,
  which says what the camera has to do), and the work that keeps them in step.
  It sets the globe up through `GlobeBinding`, in SatvisRender, which keeps what
  it was given and replays it to a renderer that arrives late, once its shaders
  compile; the renderer's own setters are internal to the package, so only
  questions go to it directly. It watches the models with `Observations`
  rather than taking callbacks, so anything can watch them too. The views read it and call it and
  hold nothing else but what is on screen, so that what opens the app with a
  state of its own (a link, a restored scene) sets it in one place.
- A link is the view, as on the web (ADR 0001): `LinkCodec` reads one onto its
  preset's defaults, `SceneState` turns that into the app's terms and back, and
  `Session.open` applies it, replacing what is shown; `Session.link` writes the
  view back. Parameters the app does not honour (`surface`, `msaa`…) are kept as
  they came and written into every link it makes, and so are the layers it does
  not draw (`MapLayers`): overlays, opacities, and the OSM and ArcGIS base maps,
  for which it draws the preset's. Past a component's budget it
  switches off once, on the crossing, as on the web (ADR 0001,
  `ComponentBudgets`); switched back on, labels draw at any count, a quad per
  glyph from one glyph atlas (`LabelText`). Sharing is the Bookmarks sheet's,
  which hands the system's share sheet the link itself, so that it shows the
  site's own preview. The top-right corner is the web app's `#toolbarRight`,
  with the same buttons and labels, and Hide UI is the Graphics panel's first
  row, as on the web. The web offers the compass only where the browser has
  device orientation; the camera is the app's alone (ADR 0013). On an iPad, as
  on the web, the column hides under the info card, which has its own Track and
  Close; an iPhone's info sheet leaves it in place. satvis.space links open the
  app as universal links: the site's
  `public/.well-known/apple-app-site-association` claims `/ot` and `/` with a
  query, and `satvis.entitlements` the `applinks:satvis.space` domain, which
  needs the Associated Domains capability on the App ID. The simulator builds
  here are unsigned and carry no entitlements, so a universal link needs a
  signed build on a device; `SATVIS_LINK` takes the same path from
  `Session.run`: applied and recorded as an opened link.
- Every change to the view is a step back, as on the web every change to the url
  but the clock's pushes a history entry: the window's undo manager keeps them
  (`Session.undoManager`, the environment's), so Edit > Undo and Redo, ⌘Z and
  ⇧⌘Z and the system's undo gestures take them back and forth, named for what
  changed ("Undo Track", `ViewHistory`). The session watches its link as the
  analytics do, so a panel needs nothing of its own. A link opened is one step,
  taken once what it sets is shown, before its groups load, so a change made
  meanwhile is a step of its own; the satellite it follows and the sky it stands
  in, which wait for them or the location, join it. A benchmark's scenes are no
  step, and a step is taken by opening its link, whose stations come back as
  visits. A field being edited keeps its own undo: a UIKit field has an undo
  manager of its own, and on the Mac the field editor's typing, the latest on the
  window's, is undone first. Shake to Undo and the three-finger gestures act
  only through a first responder, so on iOS too the globe's view takes the
  keyboard wherever no field has it, and back from a field that ends editing:
  iOS key commands come from its responder chain. The UI test shakes the
  simulator, which hands ⌘Z only to the first launch after it boots.
- The globe's gestures are SwiftUI's, not UIKit recognizers on the MTKView, so
  the controls laid over it take the touches that land on them. They go to the
  renderer, which steers whichever camera its `CameraMode` says is in use: the
  free one over the globe, one following a satellite or a station, or the sky
  view's. A camera ignores a gesture that is not finite: once two fingertips
  meet, RotateGesture reports NaN, and a NaN heading drew a black globe until
  relaunch (TestFlight build 15). A camera that is not finite anyway is put back
  home and logged as a fault.
- The free camera is CesiumJS's (`OrbitCamera`, ADR 0009): it looks at the ground
  under the view's centre, the pivot, from its range, turned by its heading and
  tilted from straight down to the horizon. A drag moves the pivot, the ground
  ahead foreshortened by the tilt; a pinch the range, a share of the distance to
  the ground each step, down to a metre; a twist turns about the pivot; and two
  fingers dragged up or down tilt it, at a quarter of their midpoint's travel, as
  CesiumJS's pinch does (`TiltGesture`), and move nothing else meanwhile. Each
  gesture first moves the pivot along the line of sight onto the terrain loaded
  (`pivotOnGround`), as CesiumJS picks the ground to turn about, so a pinch slows
  as the ground comes near. Untilted, it looks at the Earth's centre as it always
  did, so the home view's pixels are as they were. Only the free camera tilts: the
  map, what is followed and the sky view do not, as on the web. The view kept for
  the next launch and the bookmarks are links, which hold no free camera; a
  replay's view to go back to (`CameraView`) keeps the tilt, and so does the
  free camera a broadcast leaves (`OrbitCamera.facing`). Picking hides what the
  ellipsoid hides, as the labels' shader does: a sphere of the polar radius lay
  kilometres under an eye near the ground.
- One finger held still for half a second opens the globe menu where it
  touched (`GlobeMenu`), as a right click does on the web: a station placed or
  looked up from there, or the station under it looked up from or removed. It is
  a popover anchored at the point, since a SwiftUI `Menu` opens only from a
  control and `contextMenu` knows no point and lifts the whole view. SwiftUI
  still reports a tap when a hold just past half a second lifts, which closed the
  open panel, so `GlobeView` drops the tap of a finger that opened the menu, and
  its drag, which turned the globe out from under it; a hold that opens nothing,
  as in the sky view, stays a drag. The touch is followed by a `GestureState`,
  not by `SpatialEventGesture`'s event ids, which are the same for every touch.

## The sky view

- The sky view (ADR 0003) is the same renderer from the ground (`SkyCamera`,
  `SkyFlight`). The crosshair, the tapes, the trace and the card read the
  renderer's last frame (`DrawnFrame`, `SkyTargets.swift`). The lock places only
  the satellites near the crosshair, by each one's direction kept for a second
  of the clock: placing all 16,755 active ones cost an iPad mini 8.6 ms of the
  main thread, 15 times a second (14 measured), and with them a Debug build
  managed 5 frames a second. The lock's card is the web app's (`SkyCard`, held
  to `skyCard.ts` by the parity fixtures), its numbers in the region's
  conventions as every other number's (`Formats`, ADR 0015). Compass aiming
  (`SkyCompass`) can only be tried on a device: the simulator has no motion
  sensor. Where it stands is the web's (ADR 0003): the one station named
  "Geolocation", moved to the device each time, unless a link
  or a station's panel names one; the app writes the observer first into the
  links it makes, as a link's sky view stands on its first station. What cannot
  be seen (ADR 0010) is dimmed or hidden by the point and label shaders, from
  the frame's sun and how dark the observer's sky is (`SkyJudgement`): per
  satellite on the CPU it would cost what the lock costs, every frame. A dimmed
  3D model is drawn blended whole; the card's verdict is the same `Visibility`,
  in double precision. The camera's picture can show behind it (ADR 0013,
  `SkyPassthrough`, `CameraLens`); whatever stops the compass stops the camera,
  in `SkyAim.watchAiming`. The simulator has no camera: check it on a device.
- Walking (ADR 0003) is the web app's `SkyMovement`, as `SkyWalk`, on a Mac's
  keyboard: W, A, S and D along the aim's azimuth, by their places on the
  keyboard as the web's `code`, E and Q the eye height (`SkyCamera.eyeHeight`,
  2 m to 5 km, reset on entry), Shift eight times faster. The rig moves the
  camera each frame (`CameraRig.stepWalk`), and once the keys have been still for
  0.35 s the renderer reports where it stands (`GlobeBinding.onSkyWalk`) and the
  station it stands on moves there, keeping its name and place
  (`StationList.relocate`): one station move, one prediction and one link a walk.
  Leaving drops a walk not yet reported. Where the web left room: the ground under
  a walk is the finest terrain loaded, read every frame as the sky view's always
  is, so there is no throttled measurement to finish; a station is rounded to
  four decimals, and the camera stays where it walked rather than step the few
  metres to the rounded place (`GlobeBinding.moveObserver`); a link's station
  moves without being saved.

## The 2D map

- 2D is the web app's flat map (ADR 0009), the Globe panel's 3D | 2D and a
  link's `scene=2D`: CesiumJS's SCENE2D in its geographic projection, drawn from
  `MapCamera` (centre, span across the view's longer side, heading). The rig
  keeps it beside the globe camera; a switch keeps the place, the middle of the
  globe's view at its scale there, its tilt dropped, or the web app's opening view
  (five radii across, 287°) from where the whole disc shows, and back, straight
  down. The map repeats east and west, zooms in as close as the free camera comes,
  and out to its whole width across the view, no further, so a point is drawn
  once, at the copy nearest the centre (`MapCamera.maximumSpan`). Each pass has
  a 2D vertex function in `Shaders/Map.msl`, so 3D's are untouched, and
  `ScenePass` draws the map with them: positions are metres of the map from the
  view's centre, a satellite placed by Bowring's geodetic latitude as Cesium's
  2D places it (`geodeticPosition` on the CPU, `mapPosition` in the shaders,
  which taps and placed stations go back through, `DrawnFrame`). Tiles are the
  globe's, laid flat by their texture coordinates and refined by metres per
  pixel, without terrain; a line's segments are quads of their own, so none
  stretches across the map at the antimeridian. The orbit there is Cesium's
  path, where the satellite is at each instant, not the inertial ring of 3D: on
  the map that ring left the satellite's own path. No stars, atmosphere or
  sensor cones, as on the web. Tracking holds what it follows in the middle at a
  scale of its own, which a switch of projection carries over from the tracking
  camera's range and back; a drag does nothing. The sky view is drawn in 3D and
  goes back to the map. A change of projection draws one frame more of the old
  one, keeps it, and fades it out over the new for 0.35 s (`ProjectionFade`), so
  it covers the landing out of the sky view too.

## Panels

- The menu column and its panels are the web app's (`Satvis.vue`'s `menuItems`
  and its toolbar panels; `Panels/ToolMenu.swift`, filled in `Panels/GlobeTools.swift`): the
  same entries, Lucide icons and order, the hover hints trimmed to what the app
  has and read by VoiceOver, and each panel less what the app does not draw.
  Every surface over the globe is drawn (`PanelStyle.swift`) rather than Liquid
  Glass, whose blur cost the compositor 5 ms of GPU a frame. Not system menus:
  iOS 26 grows one out of its control, in the column's place, and it holds
  ticked lists alone.
- The column goes by the horizontal size class, never the idiom: open where it
  is regular (an iPad, an iPhone Duo open, a Max phone lying down), folded where
  compact, and set so again whenever it changes, as a Duo opening or closing
  changes it under a running app. Satellites goes by it too: a panel beside the
  column where it is regular, as on the web, closed under the info card it opens
  (`BrowserPanel`); a sheet where it is compact, a list too long for a phone's
  card (`BrowserView`). The panel's list scrolls itself, told the room under the
  title (`panelRoom`) rather than capped by a frame, which grows to its cap. The
  column's entries scroll too, under a fixed toggle, where they are taller than
  the room above the clock deck.
- The sheets over the globe are one `sheet(item:)` (`AppSheet`): SwiftUI presents
  one at a time from a view, and a changed item swaps one for the next, as a menu
  entry tapped under an iPhone's info sheet does. Each closes the open panel, the
  custom satellites' too, opened from the Satellites panel: left open under it on
  an iPad, the panel's list measured itself in a loop as the sheet's keyboard came up.
- Bookmarks are the web app's (ADR 0011, `BookmarksView.swift`): the code that
  describes and names them (`Bookmarks` in SatvisCore) is held to its
  `src/modules/util/bookmarks.ts` by the parity fixtures. The featured ones are
  the route's preset's, from the group index (`GroupIndex.featured`). A
  bookmark's picture is the renderer's next frame (`GlobeRenderer.snapshot`), a
  featured one's the site's, at the path the index gives (`GroupRepository.image`). A launch on the test catalog
  keeps its bookmarks apart, so every UI test starts with none.
- The Globe panel's camera mode is the web app's `camera` (`CameraFrame`, kept
  in links): Fixed, or Inertial, where the free camera is turned back each frame
  by as far as the Earth has turned (`OrbitCamera.holdInertial`, the Greenwich
  hour angle the satellites are rotated by), so the Earth turns under it and a
  scrubbed clock spins it.

## The Graphics panel

- The Graphics panel's "FPS" is the web app's performance panel, kept in links
  as `fps=true`, or `fps=graph` with the last five seconds' graph of each frame's
  work against the frame budget a tap opens (`PerformanceOverlay.swift`, `FrameMeter` in `FrameStats.swift`). It
  shows fps, CPU and GPU ms, load, memory and satellites, defined and laid out as
  the web's (ADR 0016), measured only while something asks (`measureFrames(_:for:)`), and
  never changes pacing: paced, it says so, and the load is the figure. Read it
  on a device: the simulator runs on the Mac's CPU and GPU. For where
  the time goes, profile a Release build with Instruments' Time Profiler
  (`xcrun xctrace record --template "Time Profiler" --attach <pid>`). Pointing
  `SATVIS_API` at `https://satvis.space`, without the slash, measures the real
  data and counts nothing (see Analytics).
- The Graphics panel's "Pixel ratio" is the web app's (`pixelratio`, kept in
  links): the globe drawn at 1 pixel a point, or halfway to the screen's own
  (2 on a 3x iPhone; `PixelRatioLadder`), instead of the screen's own,
  which the system scales up (`ScaledMTKView` in `GlobeView.swift`). The
  renderer sizes everything placed on the screen in points times the drawable's
  pixels a point, labels included, so only the sharpness changes; the map
  refines a level less, as its error is measured in the drawable's pixels. On an
  iPad mini, before the shaders took fast math, the default view took 10.5 ms of
  GPU a frame at native, 6.7 at 1.5 and 2.8 at 1.
- The Graphics panel's "Frame rate" caps the globe at 30 or 60 frames a second,
  or Max, the screen's own (`preferredFramesPerSecond`, 120 asked): 120 on a
  ProMotion screen, which an iPhone gives an app only with
  `CADisableMinimumFrameDurationOnPhone` in `Info.plist` (without `OnPhone` it
  is ignored, and held 120 to 60). The simulator reports 60 whatever it models.
  That rate is a cap: a frame is skipped, and the last one left on screen, while
  nothing has been set or loaded, the camera stands still and no satellite can
  have moved half a device pixel, as the web app paces CesiumJS's render on
  demand (`RenderPacing`; the default view draws 4 frames a second). Paced, a
  frame is drawn on the first refresh by which something could have moved that
  far, so the rate falls on a divisor of the screen's: every active orbit draws
  10 or 12 frames a second on an iPad mini, and every frame while MMS 1's line
  passed within 50 km of the camera. An orbit's line is bounded by the Earth's
  turn within the camera's radius and its distance to the segments `Lines.msl`
  draws. Bounded at its apogee's, MMS 4's line 2,000 km away drew 30 frames a
  second or every frame. Taken at its samples less its farthest step, thousands
  of kilometres on an eccentric orbit, every active orbit drew 20 frames a
  second at one hour and at another as many as the GPU could, 45; at its
  segments as stepped coarsest, 20 or 15. Leaving out what of a line lies
  off the view saved no frame and cost 2 ms a bound (`FramePacer.pixelRate`).
  Whatever changes what is drawn has to say so (`needsDraw`, or the surface's, the
  models' and the ground tracks' revisions). While the frames fall behind, a
  frame begins only once a drawable is free (`DrawableGate`): MTKView's
  `currentDrawable` blocked the main thread 20 ms a frame with every active
  orbit. A `CAMetalDisplayLink` dropped 2 % of the sky view's frames, called
  after SwiftUI's redraw of its instruments. A frame is drawn for the instant it
  will be shown (`FramePresentation`): the clock and the flights, not a drag.
  Every active orbit on an iPad mini, shown 16.7 or 33.3 ms apart, then moves by
  the screen's steps in 99 % of the frames rather than 30 %. The rate stays the
  one chosen, not a steady divisor below it: at 45 fps the eye trails a
  satellite 12.6 ms on average, at 30 16.7.
  Links keep it as `framerate`, as on the web.
- The Graphics panel's "Benchmark" is the web app's `bench=true`, kept in links
  the same way (`Benchmark.swift`, `Benchmark/BenchmarkPanel.swift`,
  `BenchmarkReport.swift`, ADR 0016): the route's benchmark scenes, served with
  its preset in the group index (`GroupIndex.benchmarkScenes(preset:)`), each
  scene's link opened in turn, waited for until everything active is drawn
  (`SatelliteLayer.draws`), then settled and recorded (`FrameRecording`). Only an
  unpaced scene draws every frame (`drawsEveryFrame`). The report is the web's,
  version 8, its metrics held to the web's by a parity fixture; this app's own
  figures go as `x_` ones. `cpu_total_pct` is every thread's, SwiftUI's included,
  which the sky view's instruments spend more of than its renderer. `memory_mb`
  and `x_gpu_memory_mb` carry what earlier scenes left cached. A frame's GPU span
  includes other work the GPU does meanwhile, such as SwiftUI drawing the sky
  view's instruments. Bump `BenchmarkReport.version`, on both apps, when the
  metrics change; the scenes change in the worker config. A `bench=run` link
  runs it at once and prints the report, `benchscenes` naming the scenes, and
  reads as `bench=true` from then on; `bench=send` also sends the results where
  usage is shared, as on the web. `SATVIS_BENCHMARK` in the launch environment
  is `bench=send`, for a device driven from the Mac; `SATVIS_BENCHMARK=print`
  is `bench=run`, and
  `SATVIS_BENCHMARK_SCENES` (scene ids by commas) runs only those:
  `xcrun devicectl device process launch --console --device <name> --environment-variables '{"SATVIS_BENCHMARK":"1"}' org.frcy.app.satvis`.
- The panel's Sweep tab is the web app's sweep (`BenchmarkSweep.swift`): each
  step shows the first N of the whole catalog by name through
  `Session.showSweep`, with its components past every budget, and is read by the
  web's tables (`SweepPlan`, `SweepReport`, held to it by a parity fixture). The
  clock, the passes and the view come back at the end, and revalidation waits
  while a run goes. A step with ground station links adds the benchmark's
  station, which they need to draw. `SATVIS_SWEEP=quick|run|cumulative|clock`
  runs one at launch and prints its JSON, as `SATVIS_BENCHMARK` does for scenes.

## Element sets, stations and passes

- Every element set reaches SGP4 as OMM keywords (`MeanElements`). The worker's
  pseudo element sets still arrive as TLE lines; they are read into the same
  keywords at parse time, and Vallado's `twoline2rv` is never called.
- Custom satellites (ADR 0014) are read by `CustomSatellites` in SatvisCore,
  a port of `customSatellites.ts` down to JavaScript's whitespace, `Number()`
  and `Date` parsing, held to it by the parity fixtures. They are kept in
  `customSatellites.json` in Application Support (`CustomSatelliteStorage`),
  synced nowhere, and enter the catalog as `CatalogModel` starts, before any
  group, so a link naming only custom satellites loads no group to find them.
  `GPRecord.isCustom` gives one the catalog id `custom|<satnum>|<name>`, and
  everything keyed by catalog id, the renderer's satellites, `TrajectoryStore`'s
  samples and `PassStore`'s passes, keeps it apart from a catalog satellite of
  its NORAD id; a successor is never looked for across the prefix. `PassAlerts`
  builds its catalog without the session's, so it reads the file itself. A
  launch on the test catalog keeps them in a file of its own.
- Ground stations are kept in `UserDefaults` and synced nowhere (ADR 0009). A
  station has an id, and everything that refers to one holds the id, not its
  place in the list or its name: the open panel, the renderer's marker
  (`station|<id>`), each pass, and an alert, which is dropped with its station.
- Pass notifications (`PassAlerts`) are kept rather than sent once, as the web
  app sends them: the subjects are saved, and every launch, return to the
  foreground and background refresh predicts them again from the newest element
  sets and replaces the pending ones with the earliest 64, iOS's limit, two a
  pass (`PassNotificationPlan`). Over a busy station those can run out within
  hours, so the app asks to be woken before they do (the `.backgroundTask` in
  `SatvisApp.swift`). To run that refresh, pause the app in the debugger and
  `e -l objc -- (void)[[BGTaskScheduler sharedScheduler] _simulateLaunchForTaskWithIdentifier:@"org.frcy.app.satvis.passes"]`.

## Privacy and analytics

- `satvis/PrivacyInfo.xcprivacy` is the privacy manifest App Store Connect
  requires: no tracking; product interaction collected for analytics, and a
  coarse location (the sky view's station, to the whole degree, in a page view's
  link), and performance data (the benchmark's results, sent by hand, and a
  frame the GPU failed, a hang as Apple counts one), all linked to no one;
  `UserDefaults` read by the app alone, and the system uptime the renderer's
  flights are timed by. The PostHog package brings its own manifest for the APIs
  it uses and the usage data it sends, and its crash reporter one claiming crash
  and diagnostic data, which nothing collects: crash capture is off. Add to the
  app's with every required-reason API and every data type collected, and keep
  the App Store privacy label in step with it.
- Analytics (`Analytics.swift`) is posthog-ios, reporting to the web app's
  project (ADR 0009): a `$pageview` of the view's link whenever the view
  changes, the clock aside (toggling the FPS switch or the benchmark panel
  counts, as it does on the web), its ground stations cut to the whole degree as
  the web's `posthogPrivacy.ts` does (`sanitizedForAnalytics`, held to it by the
  parity fixtures). It reports only from a release build whose site is
  `https://satvis.space/` exactly (`WorkerClient.production`), with PostHog's
  project key and host, which are not committed: copy
  `Config/Analytics.example.xcconfig` to the gitignored
  `Config/Analytics.xcconfig` (`Config/App.xcconfig`), and check a change with
  a Release build in the simulator, whose events carry `$is_emulator`. Opted out
  ("Share usage data" in About), PostHog is not set up at all, so nothing is
  sent, not even its remote config.

## The Mac

- The Mac app is this target built for macOS (ADR 0017): the views are shared,
  laid out as an iPad's, since the Mac's window is given the regular size
  classes. `Platform.swift` answers what UIKit and AppKit answer apart (the
  clipboard, the share sheet, images, the device for the benchmark), but reduced
  motion, which `GlobeRenderer.reducesMotion` answers for the renderer's own
  flights and the app's,
  and `satvis/macOS/` holds what only the Mac has, such as the stand-ins for the
  compass and camera (`SkyDevices.swift`), whose controls are not shown
  (`Platform.aimsByDevice`).
- The globe's `MTKView` sizes its own drawable on the Mac (`ScaledMTKView`): AppKit
  sizes it by the window's backing scale, which changes when the window moves to
  another display, and the Graphics panel's pixel ratio has to win over it. It
  draws nothing while the window is covered or minimised, which AppKit's display
  link does not stop by itself. The frame rate's ceiling is the refresh rate of
  the screen the window is on (`GlobeRenderer.window`), as a Mac's displays each
  have their own.
- On the Mac the globe takes AppKit's events itself (`GlobePointer` in
  `GlobeView.swift`) rather than SwiftUI's touch gestures, as CesiumJS takes a
  mouse: past a 3-point slop a drag turns it, a right drag zooms (`DragZoom`), and
  a middle drag or one with Control held tilts it (`TiltGesture`); a click selects
  once the double-click interval has passed; a right click or a Control-click
  lifted without a drag, or a force click, opens the globe menu, where the iPhone
  holds a finger still, as the web app opens it on Cesium's right click rather
  than on the press, which would open it at the start of every right drag; and a
  scroll zooms as a browser's wheel zooms the web app's globe (`ScrollZoom`). The
  trackpad's pinch and twist are the iPhone's. The Spacecraft tab's model
  zooms by the scroll too (`WheelZoomingView` in `SatelliteModelView.swift`), as
  the web app's does with a mouse: SwiftUI has no wheel gesture. The globe takes the keyboard
  wherever no field has it, and back from a field that closes (the window's
  first responder, watched): the arrows move it, + and - zoom, the space bar
  plays or pauses the clock, and Escape shows the UI, else closes the panel,
  else the selection, as the web app's Escape does; in the sky view W, A, S, D,
  E and Q walk (The sky view).
- The clock deck's scale row takes the keys from a click, as the web app's
  timeline and ladder take focus: SwiftUI's focus, which makes the hosting view
  the first responder, so the globe leaves it be. Its arrows move the timeline 10
  minutes, an hour with Shift, or the ladder a rung, and the space bar plays or
  pauses. Escape, folding the deck or a click on the globe gives the keys back:
  the first two to the window (`makeFirstResponder(nil)`), from which the globe
  takes them. The other keys wait for that. A Mac's scroll view follows a
  trackpad's swipe but neither a mouse's drag nor its wheel, so the ladder steps
  a rung for each rung's width a drag moves, and a rung a notch
  (`WheelSteps`, which watches the window's wheel events rather than taking them,
  so clicks and sideways swipes still reach the scroll view). An iPad's hardware
  keyboard has none of these keys: the globe's are AppKit's `keyDown`, which a
  `UIView` would have to take again from SwiftUI's own focus system.
- Edit > Undo and Redo are AppKit's own, on the window's undo manager, which the
  globe's view reaches as the first responder.
- The menu bar (`SatvisCommands`) holds the menu column's panels, the
  projection, the sky view, the base map, the way home and Hide UI (⇧⌘H) under
  View; Find, Add Custom Satellites…, Track and Info under Satellite; the clock deck's controls under
  Time: play or pause (⌥⌘P), a rung of the speed ladder up or down (Faster ⌘],
  Slower ⌘[, `ViewerClock.step`, as the web app's ladder steps under its arrow
  keys) and Back to Now (⌘\), the time and the speed together as the deck's
  reset; the bookmarks; the view's link (⇧⌘C: ⌘C copies a field's text) and the
  site's links under Help. The space bar alone stays the globe's: as a menu's key
  it would be taken from every text field. What only the window holds, its
  panels, Bookmarks among them, and Hide UI (`WindowChrome`), reaches it as a
  focused scene binding, as the window's sheet does.
- The clock deck opens at launch, as the web app's does on a desktop; on a touch
  screen, an iPad's too, it starts folded (`Platform.hasTouch`, the web app's
  `DeviceDetect.hasTouch`). What the app tells the user to do is worded for a
  pointer there, in the web app's words for one, and sends them to System
  Settings (`Platform.settingsApp`). The web app's hover titles are its
  tooltips, in the same words (`tooltip` in `Platform.swift`): `help` on a Mac
  alone, since on an iPhone `help` is only the accessibility hint, which
  VoiceOver reads after a name it mostly repeats. The menu column's entries and
  an old element set's warning have that hint anyway, and take `help`.
- The info card draws its title and buttons in a bar of its own
  (`cardHeader` in `InfoPanel.swift`), as the tool panels' title row with their
  bezel-less buttons (`titleRowButton`): a Mac's navigation stack has no bar, and
  hands a toolbar and title to the window's.
- Bookmarks is a panel beside the column, as the web app's, rather than a sheet
  over the globe, and About a window of its own, which replaces the standard
  About panel and so shows the version under the app's name, as the panel
  would (an iPhone's About sheet too). The Bookmarks share stays
  `NSSharingServicePicker`, as iOS's stays `UIActivityViewController`, rather
  than `ShareLink`: the link is made as it is tapped, for the clock's minute then.
- The window hides its title bar, and the globe is drawn up to its top edge
  under the window's buttons; the panels keep to the safe area below them. The
  globe's view is handed the clicks in the title bar's strip, and moves the
  window with them, as the title bar would.
- The window keeps its frame between launches, as AppKit does by itself, and is
  no narrower than an upright iPad mini, the narrowest the regular layout is
  drawn for. Closing it quits the app: the one session lives as long as its
  window, and a window reopened would start it again over the scene it shows.
  A Mac app is never sent to the background, so the view is kept for the next
  launch as it quits (`Session.keepView`).
- Pass notifications are planned again on a timer while the app runs, set again
  by every new plan (`PassAlerts.reschedule`), as a Mac has no background
  refresh: at launch, on activation and after each edit.
- Memory pressure (`Platform.memoryWarnings`) trims the renderer's caches, as
  the memory warning does on an iPhone.
- Files go under a folder named by the bundle id in Application Support and
  Caches (`FileManager.appFolder`, SatvisData), for the unsigned build outside
  the sandbox that ADR 0017 describes.

## The Apple TV

- A target of its own (ADR 0025), `satvisTV`: `RootView` lays the menu bar, the panel it
  has open and the card of what is selected over `GlobeStage`. `TVChrome` holds which of
  the globe and the menu has the remote, and where the focus goes next; that the benchmark's
  panel is open it reads from the session (`showsBenchmark`). The session, the
  models and a few views (the sky's instruments, the model close-up, the
  acknowledgements) are compiled from `satvis/`; `PassAlerts` is a stand-in, and the
  Mac's for the compass and the camera serve the TV too.
- `RemoteGlobeView` can have the focus only while the globe has the remote, and nothing
  else is on screen to take it then. It reads the remote with UIKit, as SwiftUI has no
  drag on tvOS. Play/Pause and Back act as the button lifts: acted on as it goes down,
  the lift went to whatever had the focus by then. `RemoteMotion` in SatvisRender eases
  the ring's zoom and turn, and runs a swipe on.
- `GlobeStage` lays the globe out 1.75 times smaller than the screen and scales it up,
  so a point there is not a point of the screen: the panel fonts it uses are the
  iPhone's sizes (`PanelStyle`), as tvOS's own text styles are large already.
- Its resolution is `session.pixelRatio` read against the stage (`TVResolution`):
  `native` is the one the GPU draws in time, not the screen's. A scene opens at the one
  chosen, as it is the device's here, where on the other platforms it is the view's. The labels are set at the
  screen's own pixels to a point of the stage (`GlobeRenderer.make`'s `screenScale`),
  as the display's scale leaves out the stage's.
- The View panel has the iPhone's performance panel and the benchmark, whose runs and
  reports are the same code (`Benchmark+Status.swift` has what both panels show). Back
  ends a run, and leaving the globe to itself (Explore) lets it go on. The screensaver
  is held off meanwhile, as it would end the run, and the remote leaves the clock alone.
- What a panel or a card opening asks to focus is asked for until it is on screen
  (`TVChrome.focusRequest`), and after a full-screen cover, once that has closed.

## Packaging

- `Info.plist` is generated from `INFOPLIST_KEY_*` build settings
  (`Config/App.xcconfig`). The file
  `satvis/Info.plist` holds the keys that have no build setting, and those only an
  iPhone or iPad takes, which a build setting would write into the Mac's too;
  the Mac's is `satvis/macOS/Info.plist`. `satvis.entitlements` serves both;
  the sandbox the Mac App Store requires, with its network and location rights,
  is build settings for the Mac's SDK (`ENABLE_APP_SANDBOX` and its kin).
- The Apple TV's icon and Top Shelf image are layered PNGs, which Icon Composer does
  not make: `scripts/tv-icon.swift` cuts them from `AppIcon.icon`'s layers.
- The app icon (`AppIcon.icon`) and the launch image are cut from
  `public/logo.svg`: counting its `<path>`s from 0, 0 is the #0b222d background,
  1–3 sky, 4–6 hills, 7–49 shuttle and 50–51 exhaust. Cut them again when the
  logo changes.
- The launch animation (`LaunchAnimation.swift`, over `ContentView`) starts as
  the launch screen, its sky, shuttle and exhaust as `launch-*` image sets (the
  launch image shows no hills) stacked where `UILaunchScreen` centres the
  240-point logo, on black (`LaunchBackground`) rather than the logo's
  #0b222d, so that the globe comes up out of space with no change of colour. The
  shuttle climbs for 0.9 s after 0.3 s of ignition; the background, the sky
  and the smoke clear together from 1 s, the shuttle most of the way up, and
  are gone at 1.5 s. It takes no touches: they reach the globe under it. Reduce
  Motion and a launch with `SATVIS_TEST_CATALOG`, `SATVIS_TIME` or a benchmark
  skip it, and so does the Mac, which has no launch screen for it to start from.
