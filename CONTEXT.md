# Domain glossary

Terms with a precise meaning in this codebase. Use these names in code and
discussion; sharpen them here when they drift.

## Catalog and data

- **Satellite**: one orbiting object, identified by a catalog entry (satnum +
  name) built from a GP element set (OMM or TLE).
- **Catalog**: the deduplicated registry of satellites across all loaded groups,
  with their tags merged (`SatelliteCatalog`). It does not resolve metadata: that
  arrives attached to the record.
- **Group**: a configured list of element sets, served as one unit
  (`/api/gp/<group>.json` or the static snapshot). A group decides what is served
  and under which name, never what is true of a satellite: that is the satellite
  table's job. A group can be the **remainder** of its sources after other groups
  are taken out (`exclude`), so one upstream list is served in disjoint pieces.
- **Search-only**: a group a preset registers with `searchOnly: true`. Its
  satellites are in the catalog and can be enabled one by one, but its tags get no
  group row.
- **Custom satellite**: an element set a visitor pastes into the catalog sheet, or the native
  app's Satellites browser (TLE, or OMM as JSON, CSV, XML or KVN), tagged `Custom` and kept in
  that browser's storage or on that device, never in the url or on the worker. Its name may not
  be a catalog satellite's; its NORAD id may, so it has a catalog row and a propagation key of
  its own (`src/modules/customSatellites.ts`, `CustomSatellites` in SatvisCore, ADR 0014).
- **Tag**: a label a group attaches to its satellites, and the unit the user
  enables ("enable Weather"). A tag belongs to the group in the config, not to a
  preset or a client, so it means the same everywhere; the one exception is
  `Custom`, which a browser or device gives its custom satellites. A satellite can carry tags
  from several groups. Tag names must not contain a comma.
- **Preset**: the starting configuration of a route: a title, the groups to
  register, default url parameters, and its featured bookmarks. Defined in the worker config and served
  with the group index. A client ignores a default it has no use for. The url
  carries only deviations from the preset, so the same query string means
  different things on different routes.
- **Satellite table**: the static per-satellite facts, keyed by NORAD id and
  independent of the groups that serve those satellites. Contributors: curated
  rows from every config (`worker/src/config/satvis.core.yaml`, plugin configs),
  `modelFile` rows from the model manifests, `imagery` from the imagery manifest,
  and the **upstream tables**, **SATCAT**,
  **GCAT** and **CEOS**, read from KV at refresh time. Every field has one upstream owner, and a
  curated row may override any field, extending its upstream row rather than
  replacing it (`SatelliteTable`, `docs/adr/0008-gcat-and-field-ownership.md`).
- **Upstream table**: a catalog stored whole in KV as the file upstream served, or
  for CEOS the file put together from its lists, gzip-compressed, with its parsed rows and a **table status** beside it
  (`worker/src/gp/upstream.ts`): SATCAT, GCAT's catalog, organisations and
  payloads, and CEOS's. Stored only by `push-catalog` (`PUT /api/upstream/<name>`) and the
  Worker's own fetch, each conditional on the stored ETag; every check parses the
  file again, and every GP refresh reads the rows. Not a group
  source: it selects nothing and only enriches satellites some group already
  carries, so losing it costs enrichment freshness and no group.
- **Table status**: when an upstream table was last stored (`updated`) and last
  asked for (`checked`), with its ETag, size, rows and last error. `/api/status`
  serves them with each group's last write, and marks `stale` what is overdue.
- **SATCAT**: CelesTrak's satellite catalog: launch date and site, operational
  status, orbit type and decay (`docs/adr/0006-satcat-enrichment.md`).
- **GCAT**: Jonathan McDowell's catalogue: what a satellite is, its country,
  operator, purpose, class, manufacturer, bus, mass and size, for payloads still in
  orbit. About
  twelve weeks behind on new satellites. CC BY 4.0
  (`docs/adr/0008-gcat-and-field-ownership.md`).
- **CEOS**: the CEOS MIM database, the space agencies' yearly survey of their Earth
  observation missions: which instruments a satellite carries, and what each is. One
  mission per satellite, per hosted payload, or per whole constellation, so its NORAD
  id is believed only where SATCAT's launch date confirms it. Its upstream table is one
  file put together from its mission, instrument, combination and waveband lists, with
  the snapshot's version as its ETag. CC BY 4.0 (`docs/adr/0018-ceos-instruments.md`).
- **Instrument**: one sensor a satellite carries, as CEOS names it ("MODIS"), with its
  full name, its **kind** (CEOS's technology, "Imaging radar (SAR)"), its **bands**
  (CEOS's waveband classes, "VIS", "TIR", "C-Band"), its finest resolution and its
  **nominal swath** (`nominalSwathKm`). **Retired** once CEOS says its mission is
  over, though the satellite is still up. Upstream metadata, `instruments`, listed in the info panel's Instruments
  tab. Not the sensor cone or the swath extents, which are curated and drawn: the
  nominal swath is a published total width, shown and never drawn.
- **Imagery manifest**: the hand-written list of the layers that show an instrument,
  `worker/src/config/satvis.imagery.yaml`. Written by satellite, then instrument; the
  generator turns it into each satellite's `imagery`
  (`docs/adr/0019-imagery-manifest.md`).
- **Instrument imagery**: one layer of one imagery provider that shows one
  **instrument** of one satellite, as a record's `imagery` carries it: the provider,
  the layer's id there, what the picture is, and when it has frames. Curated metadata,
  shown as a card in the info panel's Imagery tab, the default first, and drawn
  on the globe from there where the entry carries its tile set (ADR 0020). A layer
  named for a service ("GOES-East") is the imagery of whichever satellite provides it
  now, from the day it took over. Not a
  **basemap** or an **overlay**, which the Map panel draws on the globe.
- **Granule**: a few minutes of one instrument's swath as its provider files it: six
  minutes for VIIRS, with its start, whether it was sensed by day, and the ground it
  covers, as NASA's CMR lists it (`Granule` in `src/modules/util/cmrGranules.ts`).
- **Granule layer**: instrument imagery shown granule by granule, whose entry names the
  collections that list its granules (`granules`), CMR's or EUMETSAT's Data Store's: a GIBS
  layer of one granule a frame, or a layer whose frames hold more (a EUMETView swath or
  orbits, a GIBS day), cut to each granule. The globe shows it as the granules
  behind the clock, not one frame: each appears, outline and pixels, once the clock passes
  its start, and goes 50 minutes later (`GranuleImagery.ts`, ADR 0023). Where the
  satellite is drawn, the granule under it fills in behind the ground track fan instead, and
  gets its outline and layer once the satellite has passed it. A `cmr` entry,
  of kind `outline`, is one with the outlines alone, for a satellite whose granules no
  provider pictures. The "recorded swath" in docs and code; the interface calls it
  **Passes**, its imagery type. The timeline shades where it has granules.
- **Imagery type**: what a layer of instrument imagery shows, named for what the user sees:
  Passes (a granule layer), Daily mosaic, Latest orbits, Live view, World mosaic (a
  composite the globe draws, `mosaic` in code) and Scene archive (a composite of viewer
  links). Every card and satellite's Map panel button names a layer by it, not by its
  colours; the World mosaic row's buttons, all of one type, are named by their picture
  (`imageryType`, ADR 0024). _Avoid_: kind, which is an entry's `rgb` or `outline`, and a
  Map panel layer's `satellite` or `composite`.
- **Overpass replay**: the clock set back to a pass over a station and playing, with the
  camera on the pass and, where CMR recorded the pass by day, its granule layer on,
  so the swath builds up behind the satellite. Started from a pass in the Passes table; the
  replay bar over the clock picks the **replay camera** (nadir, tracking or broadcast), steps
  to the table's recorded overpass before or after, of any satellite or station, and exits.
  A replay is a link: `imagery`, `time` and `replay`, the station. Not the recorded swath, a layer that follows the clock wherever it is.
- **Chase**: how tracking frames a satellite while its recorded swath is on: from behind
  and above, looking down onto the ground under it, so the swath fills the view. The
  replay camera that tracks is called **Tracking** (`tracking` in code), and takes it.
- **Data availability**: what satvis has for a satellite: instrument imagery (as a map
  layer the globe draws, or as a viewer link only), CEOS instruments, a 3D model. A
  catalog facet whose picks are all-of (`docs/adr/0021-finding-imagery.md`).
- **Kind family**: one of ten groups of CEOS's instrument **kinds** ("Optical imagers",
  "Radar"), the instrument kind tree's parents in the catalog sheet. Satvis's, not CEOS's.
- **Imagery provider**: a service that holds instrument imagery, and mostly has its own
  viewer for it (`gibs`, `eumetview`, `copernicus-browser`; `georing` has none, and links to its repository). A record names it; each app has a
  table of the ones it knows (`src/config/instrumentImagery.ts`). Not
  `imageryProviders` in `CesiumLayerProviders.ts`, the Map panel's layers.
- **Composite**: instrument imagery that shows several satellites, not told apart: a
  Copernicus Browser dataset, a geostationary ring. Listed once in the imagery manifest's
  `composites` with its satellites; each record carries it as `merged`. The Map panel
  lists it once. _Avoid_: merged layer.
- **Bus**: a spacecraft design, as GCAT names it (`Starlink V2M`, `A2100`); one
  bus serves many satellites.
- **Satellite metadata**: the bag of static facts a GP record carries beside its
  element set, given meaning only by the frontend
  (`src/config/satelliteMetadata.ts`). Provenance is per field, and decides what
  an absent field means:
  - **curated**: hand-written for a few dozen satellites, attached by the worker;
  - **upstream**: from SATCAT, GCAT or CEOS, one owner per field, attached by the worker.

  The orbit class is not in the bag: the frontend derives it from the element set
  (`CatalogEntry.orbitClass`). A satellite in neither table still has one, and uses
  app defaults for the rest.

- **Model manifest**: a `models.yaml` that lists 3D model files and what each
  depicts, by NORAD id or by GCAT **bus**: the `data/models` submodule's, and any
  plugin's. The generator turns a NORAD id into that satellite's `modelFile`, and a
  bus into an entry of a map the refresh applies to every satellite of that bus; a
  listed NORAD id wins. The refresh gives every satellite with a model file a `model`
  object, the file and its lower-detail copies, which apps read; `modelFile` stays for
  apps released before it. A satellite matched by neither has no model; models are
  never looked up by name (`docs/adr/0007-model-manifest.md`).
- **Lower-detail copy**: a model file simplified for a small size, which a manifest
  lists under its model's `lods` with the largest on-screen size it is drawn at
  (`maxPoints`). It reaches a record as `model.lods`, beside the file the record ends
  with, and an app draws it while the model is that small and untracked.
  A model's **levels** number its file 0 and its copies from 1, most detailed first.
- **Group store**: the persistence seam of the GP refresh pipeline (groups, the index,
  the upstream files and their statuses), with a Workers KV adapter (API, ingest and
  Docker schedule, `worker/src/gp/store.ts`) and a disk adapter for the static
  `data/gp/` snapshot (`worker/scripts/diskStore.mjs`), both held to one contract
  (`worker/test/storeContract.ts`). Nothing outside the KV adapter knows its key layout.
- **GP source**: where the frontend gets GP data: the worker API when the probe
  succeeds, else the static `data/gp/` snapshot, with a per-request API → static
  fallback mid-session (`src/modules/util/gpSource.ts`).

## Satellites on the globe

- **Orbit class**: the orbit regime (LEO, MEO, GEO or HEO), derived from the
  element set and never configured, so every satellite has one and it cannot
  contradict its orbit (`orbitClassOf`). It sets the point colour, the badge in
  the satellite browser, and whether the satellite gets a ground track and a
  sensor cone at all.
- **Orbit kind**: an orbit class's subdivision, as GCAT names it: a LEO's
  inclination band (equatorial, intermediate, polar, sun-sync, retrograde), a GEO's
  station keeping, a Molniya HEO. GCAT's `opOrbit` gives it, or, for a satellite GCAT
  does not list yet, the element set by GCAT's bounds (`CatalogEntry.orbitKind`,
  ADR 0012). GCAT's "sun-sync" is a 95–104° band, not the info panel's SSO, a
  precession test.
- **LTAN**: the local time of the ascending node, the mean solar time at which a
  satellite crosses the equator northbound; the LTDN, southbound, is 12 hours off. A
  sun-sync orbit holds both (`ltanHoursOf`).
- **Equator crossing**: a sun-sync orbit's pass over the equator at one node, its local
  time and direction: northbound at the LTAN, southbound at the LTDN. Each orbit has two,
  12 hours apart (`EquatorCrossing`, `crossingsOf`).
- **Daylit crossing**: whichever equator crossing of a sun-sync orbit falls between 06:00
  and 18:00: what "a 10:30 orbit" means. The catalog's chart counts each satellite once
  there (`daylitCrossingOf`, ADR 0012), or at both crossings in its 24-hour view.
- **Programme**: GCAT's name for the project a payload belongs to, often a phase of one
  ("Starlink 2MO S1"). Upstream metadata, `program`.
- **Constellation**: the family a programme belongs to, its first word ("Starlink"). The
  catalog's grouping by what a satellite is part of, unlike a group, which is only how
  CelesTrak serves it.
- **Element set age**: the time from an element set's epoch to now. Old ones place a
  satellite less exactly; an active satellite's is under a day.
- **Catalog sheet**: the crossfilter over every satellite, opened from the Satellites
  panel (ADR 0012): every chart is a filter, counted under every filter but its own.
- **Swath extent**: the cross-track distance from the ground track to the edge of
  a sensor footprint, per side (starboard = velocity bearing + 90°). A swath is a
  pair of extents, not a halved width: the sides differ when a sensor is tilted.
- **Ground track fan**: the component of an instrument's scan line, a thin fan from the
  satellite across the track to its swath extents, so its line on the ground is the
  ground track ribbon's edge at the satellite. Not the sensor cone, which stays round. A
  granule fills in behind its plane (ADR 0023).
- **Component**: one visual part of a satellite that can be switched on on its
  own: point, label, orbit, orbit track, ground track, ground track fan, sensor cone, 3D model,
  ground station link (`src/config/components.ts`). Component names must not
  contain a comma. How each kind is drawn, kept current and re-cut is its own module
  (`COMPONENT_KINDS` in `src/modules/componentKinds.ts`).
- **Activation**: which catalog entries exist as live satellites: tag-enabled
  entries minus per-satellite opt-outs, plus name-enabled entries, plus the
  tracked satellite. Carried as three lists (enabled tags, enabled satellites,
  disabled satellites) that can only be validated together
  (`src/modules/satelliteActivation.ts`).
- **Tracked satellite**: the satellite the camera follows. At most one, and the
  only value the globe reports back. Mutually exclusive with the sky view: while
  the sky view is up nothing is tracked, and an attempt to track is undone.
- **Sampled trajectory**: the sliding window of a satellite's positions (half an
  orbit back, 1.5 forward) in the fixed and inertial frames, kept fresh as time
  advances (`SampledTrajectory`). It lives as long as the satellite is active,
  whichever components are on, and a stopped one stays empty. Samples arrive in the
  fixed frame; the inertial frame is derived from them on demand (see **Pseudo-fixed**).
- **Lane**: one propagation worker and the traffic bound for it. A satellite
  belongs to one lane for the whole session, chosen by a pure function of its
  satnum (`laneIndexFor`), so the pool keeps one satrec per satellite and one
  record-sent set holds for the whole pool (`src/modules/util/sampleSource.ts`).
- **Pseudo-fixed**: the Earth-fixed frame the samples are stored in: TEME rotated
  about Z by the Greenwich hour angle, with UTC taken as UT1. It needs no loaded
  data, so the propagation worker produces it. The true inertial frame (ICRF)
  needs Cesium's IAU data, so it stays on the main thread and is computed only for
  trajectories that draw an orbit (`src/modules/util/temeToFixed.ts`).

## Passes and ground stations

- **Ground station**: a named point on the ground that passes are computed
  against. The list order is presentation only: which station the sky view stands
  at is a separate designation (`sat.observerStation`), not a rank. The menu calls
  the list Locations; its panel edits the list in place and opens a station's
  passes. Its My location moves the one station named Geolocation
  to where the device is, or adds it, first in the list (`placeGeolocation`). Every
  edit goes through the sat store's station edits (`addGroundStation`,
  `moveGroundStation`, ...), which keep the designation on its station.
- **Pass**: a time range in which a satellite serves a ground station, by
  line-of-sight elevation ("elevation" mode) or sensor footprint overlap ("swath"
  mode). In swath mode the side of the ground track the station is on matters,
  because a tilted sensor reaches further on one side. A pass is predicted; a past one of
  a satellite with a granule layer is also the overpass CMR recorded in it, which says
  whether it was imaged (`passImagery.ts`).
- **Overpass mode**: how passes are computed: "elevation" or "swath".
- **Pass predictor**: the single owner of pass prediction for one satellite:
  ground stations, overpass mode, the recompute window guard, the pass list and
  its Cesium time intervals (`PassPredictor`).

## Views and camera

- **View mode**: where the viewer looks from and in what projection: the globe in
  3D, 2D or Columbus, or the sky view. Exactly one is active. The app's
  vocabulary, not Cesium's: the sky view is not a Cesium scene mode
  (`src/config/viewModes.ts`). The native app has no Columbus, and holds the
  view mode as two parts: whether the sky view is up, and its `GlobeProjection`,
  3D or 2D, which in the sky view is the projection it goes back to.
- **Camera mode**: the reference frame the camera is pinned to: earth-fixed or
  inertial. Independent of the view mode. Not the native app's `CameraMode`,
  which is the camera the view is seen through: orbit, tracking or sky.
- **Sky view**: the view mode that stands at the observer and looks up, showing
  satellites where they are in that sky. It owns the camera, so nothing is tracked
  while it is up. It stands on whatever surface is there: terrain, or the top of a
  surface model (a roof, where a building stands at the observer).
- **Observer**: the point the sky view looks up from: the designated ground
  station. Not a separate location, so passes are already computed against it.
  Where the device is, unless something names a place: the Sky panel's My location,
  and a link to the sky view with no ground station, move the station named
  Geolocation there, or add it, first in the list (`observeGeolocation`); a
  station's info panel stands on that station, and any other link on its first
  station. If the device gives no position, the sky view does not open. The movement
  keys walk the observer, and the designated station follows once they stop
  (`SkyMovement`), keeping its name and list position. Designating another station
  while the view is up moves the view there.
- **Eye height**: how far the sky view camera is above the ground under the
  observer. Standing height by default, raised by the movement keys up to a
  ceiling (`MAX_EYE_HEIGHT`). It belongs to the view, so it is not in the ground
  station or the url: a pass is computed against the ground point.
- **Aim**: where the sky view points: azimuth, pitch above the horizontal, and
  roll about the view axis. Pitch, not elevation: a camera has an attitude, a
  satellite has a position. Only the device orientation drives roll; taking the
  aim back by hand levels the view.
- **Field of view**: how much sky the view shows, held as the vertical angle
  because both phone orientations agree on it. Zoom changes only this, never the
  aim.
- **Heading reference**: where the device's north comes from when the sky view
  aims by compass (`HeadingReading` in `src/modules/DeviceAim.ts`). Without one
  the orientation sensor's yaw has an arbitrary zero, so the sky view does not aim
  by compass (`docs/adr/0004-compass-aiming.md`). Compass aiming ends from its
  control or when a drag takes the aim back, because the sensor rewrites the aim
  on every reading.
- **Lock**: the satellite the crosshair holds: the nearest one in the crosshair's
  reach that the observer can see (above the horizon, not behind the ground, and
  not hidden for its visibility). A tap acts on it, and the detail card and on-sky
  track describe it.
- **Visibility**: whether a satellite in the sky view could be seen by eye, from
  geometry alone: visible (lit by the sun, in a dark sky, within 5,000 km), in
  Earth's shadow, in daylight (the sun above -6°), or too far. Not brightness: a
  dark-coated satellite in sunlight is visible here. The sky view dims the
  satellites that are not visible by default, or shows or hides them (`?unseen`)
  (`src/modules/util/visibility.ts`, `docs/adr/0010-sky-visibility.md`).
- **Ground height source**: where the sky view's eye height is measured from when
  the globe cannot say. The globe answers from loaded tiles every frame; a surface
  model is asked once per observer and answers with the top of whatever stands
  there (`SkyView.setGroundHeightSource`).

## Map

- **Surface model**: the 3D ground and what stands on it, drawn over the globe. At
  most one, none by default. Not symmetric: OSM Buildings adds extruded footprints
  to the globe's surface, while Google Photorealistic 3D Tiles _is_ the surface,
  so choosing it hides the globe and leaves the imagery and terrain selections
  describing nothing (`docs/adr/0005-surface-models.md`).
- **Suppressed**: a stored value kept but not in force, for example `?camera=Inertial`
  under the sky view (`src/modules/util/Suppressible.ts`).
- **Inert**: a control whose selection does not describe what is on screen,
  because a surface model has taken over. Suppression is about the store; inert
  is about the menu saying so. An inert control can still be the user's to change
  (imagery under a hidden globe) or not (an imposed terrain).
- **Basemap and overlay**: the two kinds of imagery layer. A basemap is the map
  of the world, so at most one is drawn; any number of overlays lie on top. The
  kind is a fact about the layer (`base` in `imageryProviders`), and it decides
  both the invariant and the menu control.
- **Geostationary mosaic**: the georing mosaic, `georing:mosaic`, a composite of the
  four geostationary imagers joined on one Web Mercator grid every hour. Made by the
  separate georing-mosaic project, whose glossary calls one hour a **Slot** and its
  picture a **Mosaic**; read straight from its bucket (`docs/adr/0022-geostationary-mosaic.md`).
- **Offline base map**: the `NaturalEarth` basemap, which ships with the app.
  Levels 0–3 are precached, so it is the only basemap guaranteed with no network;
  levels 4–5 are cached as they are viewed.

## Bookmarks

- **Bookmark**: a link to a scene, kept under a name with a picture: a route and the
  url parameters the stores own, never a camera position. Opening one navigates to
  the link. Kept per browser (`docs/adr/0011-bookmarks.md`). Not a preset, which is
  where a route starts, and not a view mode.
- **Featured bookmark**: a bookmark a preset ships, live and with a group or a single
  satellite, written as a link against that preset's defaults. The Bookmarks panel
  lists the route's preset's alone; one with no parameters is its default view.
  Formerly "demo". The about page and About show the default preset's as a carousel.
- **Opened link**: a link a visit started with, kept so it can be found again. A
  reload, Back or Forward is not one. "Recent" on screen.
- **Default view**: the route's preset with no scene parameter, which the Bookmarks
  panel returns to in one step.

## Time

- **Live vs pinned time**: whether the clock shows the present or another moment.
  Live by default. The clock is pinned whenever it is more than a minute off the
  present, however it got there (a `time` in the url, a scrub, a pass link, a pause,
  a fast playback speed), and live again once it is back. The deck's Live dot and
  an absent `time` always agree, so a url that drops `time` takes the clock live.
- **Clock deck**: the bottom controls that replace Cesium's animation and
  timeline widgets: pause, playback speed and scrubbing, as a control row over a
  scale row (`ClockDeck.vue`). One row that is either instrument, not a port of
  the two widgets.
- **Scale row**: the deck's lower row and the scale it shows: the **timeline** of
  wall-clock time or the **speed ladder** of playback rates. One at a time,
  switched from the control row, both dragged with the same gesture. Its height is
  fixed, so switching moves nothing else.
- **Rung**: one detent of the speed ladder, from Cesium's shuttle-ring ticks (1×
  to 86400× in both directions, `SPEED_TICKS`). The ladder rests on a rung, never
  between two. Also an option of the **pixel ratio ladder**.

## Apps

- **Native app**: the app for iPhone, iPad, Mac and Apple TV that draws the globe and its
  controls itself, with no web view, and reads the same worker endpoints as the
  web app (`docs/adr/0009-native-ios-app.md`). It replaces the **WebView app**,
  the earlier iOS app that showed satvis.space in a web view, kept only as the tag
  `ios-webview-final`. "The iOS app" means the native app on an iPhone or iPad;
  **the Mac app** is the same app built for macOS
  (`docs/adr/0017-native-mac-app.md`), and **the TV app** its own target over the same
  session and globe (`docs/adr/0025-apple-tv-app.md`).
- **Reticle**: the mark in the middle of the TV app's globe that Select picks under.
  In the sky view it is the crosshair, as on every device.
- **Ring**: the round edge of an Apple TV remote, or any remote's arrows. On the globe it
  zooms and steps the clock, or turns the globe; holding Select switches between them.
- **Scenes**: the TV app's name for the featured bookmarks, the only ones it has.
- **Menu and panel**: the menu is the column of entries at the top left (Map,
  Globe, Sky, Graphics and the rest); each entry opens its panel beside it. "The
  Map panel", never "the Map menu".
- **Globe menu**: the short menu a right click or a held finger opens on the
  globe, to add a ground station there or look up from it, or to remove the
  station whose pin it is on. Never on its own "the menu", which is the column.
- **Undo and Redo**: the native app's Back and Forward: they take back and forth
  each change to the view a link carries, the clock's aside, as the web app's
  history entries are. Not the clock deck's way back to now.
- **Parity fixture**: an output of the web app's own code for a fixed element
  set: a position, a pass, a url round trip. The native app's tests must
  reproduce it, so the fixtures are regenerated from the web code, never edited
  by hand.

## Rendering

- **Render pacing**: drawing a frame only when it would differ from the last:
  something set or loaded, the camera moved, or a satellite able to have moved
  half a device pixel. The web app's CesiumJS render on demand, the native app's
  `RenderPacing`. The sky view and tracking are never paced. The web's Graphics
  panel turns it off and on as "Render only on change"; the native app always paces.
- **Idle**: the app on screen with nobody touching it and the clock at ×1, its
  frames paced. A paced benchmark scene measures what that costs, as **load**,
  not how fast it draws: its frame rate is low by design.
- **Pixel ratio ladder**: the Graphics panel's pixel ratios, cheapest first: 1, a
  **rung** halfway to the display's own from a ratio of 2, then `native`, each named
  by the ratio it draws at. A link may name any ratio from 1 to 4; the panel marks the
  rung that draws the same. Unlike the speed ladder's, a value may sit between rungs.
- **Load**: the share of each second the busier of the CPU and the GPU spends on
  the frames. Near 100 % that side bounds the frame rate; idle, it is what render
  pacing saves.

## Benchmark

- **Benchmark scene**: a named link the benchmark measures, written like a featured
  bookmark (a query against its preset's defaults) but with no picture. Each preset
  can list its own; a preset that lists none uses the default preset's, each still
  opened on the default preset's route. Not a preset, and not the `scene` url
  parameter.
- **Benchmark step**: one thing the benchmark sets up and measures: a link, plus
  what a link cannot say (how many satellites, past the label and model budgets),
  measured paced or unpaced. Both apps run steps the same way, so a step means the
  same on each.
- **Sweep**: steps generated from parameters, satellite count × component set ×
  clock rate, rather than written as scenes. Both apps run them, from the benchmark
  panel's Sweep tab; the web's console runs them as `bench.run()`, the native app's
  launch as `SATVIS_SWEEP`.
- **Run**: one pass over a list of steps, ending in a report, and closing with the
  first step again to show whether the app drifted under it: the change in its CPU
  time, shown only past 1 ms. Runs of the same
  scenes on the web app and the native app compare row by row on one device; across
  devices nothing is meant to match.
- **CPU time** (of a frame): the main thread's work to produce one drawn frame,
  advancing the clock included, waits for the GPU or the display not. What the
  propagation worker does is in neither app's.
- **Total CPU**: every thread's CPU time over a step, in percent of one core: what
  propagation and pass prediction cost besides the main thread. On the web a floor,
  the frame callbacks plus the time the workers report.
- **Over budget**: a drawn frame whose CPU or GPU work outlasted the interval the
  chosen frame rate asks for, its budget; the performance panel and the benchmark
  report the larger side's share. Replaced "slow frame", which counted frame
  intervals and meant nothing paced.
