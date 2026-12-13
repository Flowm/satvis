# AGENTS.md — iOS app

The native app: SwiftUI with no web view, reading the same worker as the web
app. Developed with Xcode 27.2, Swift 6 with MainActor default isolation in the
app target, iOS 26 and later, and macOS 26 on Apple silicon from the same target
(ADR 0017). Xcode Cloud builds, numbers and publishes every
release; there is no fastlane. CI (`.github/workflows/ios.yml`) pins Xcode 27.2
and lints with its `swift format`: a newer formatter's rules can fail
`make lint` there. CI moves with the Xcode the app is developed on, since Xcode
26's compiler rejects code Xcode 27's accepts. Built with the iOS 27.1 SDK or
later, the app fills an iPhone Duo's screens edge to edge.

## Layout

- `SatvisKit/` is a local Swift package holding everything that is not a view:
  `SatvisCore` the element sets, propagation and the arithmetic the web app does
  on them, `SatvisData` the worker client and its disk cache, `SatvisRender` the
  Metal globe. The app target holds the views, their models and the session that
  ties them together. C++ sits behind C bridges, so no Swift module needs C++
  interoperability: `SGP4` is Vallado's reference C++, vendored byte for byte
  (`vallado/VENDOR.md`), and `DracoBridge` wraps Draco.
- `satvis/` and `satvisUITests/` are folder-synchronized: a file added on disk
  joins its target, with no `project.pbxproj` edit. A new package product does
  need one. What only an iPhone or only a Mac has goes in `satvis/iOS/` or
  `satvis/macOS/`, which `EXCLUDED_SOURCE_FILE_NAMES` keeps out of the other's
  build; a call each has its own way of making goes through `Platform.swift`.
  Build the Mac with `make build-mac` after a change to shared code: the iOS
  build compiles none of its `#if os(macOS)` paths.
- The build settings, the version number among them, are in `Config/`:
  `Project.xcconfig` for every target, `App.xcconfig` and `UITests.xcconfig`
  for each one's own. `project.pbxproj` sets none. A setting changed in Xcode's
  Build Settings editor is written into `project.pbxproj`, where it overrides
  the xcconfig; move it into the xcconfig.

**Before adding, moving or looking for a file, or changing how any part of the
app works**, read `docs/architecture.md`, the app part by part.

**After changing what the app draws or how it answers a touch**, rerun the
checks in `docs/manual-checks.md` that cover it, and put what each returned in
the commit message, not in that file. Add a check there only for what the tests
cannot hold, in a line or two.

## Tasks

They are `make` targets in `ios/`; `make` alone (`make help`) lists them and the
variables they take. `make run` opens no simulator window; follow the app with
`make logs`.

- **`test`** runs UI tests that need no network: they start a Debug build on a
  fixed catalog with no worker to answer (`TestCatalog.swift`).
- **`compare`** builds `BASE` in a scratch worktree, then shoots eight views
  with it and with the working tree's build, one after the other, and fails if
  any pixel differs (`scripts/compare.sh`, `docs/manual-checks.md` "Drawing").
  It takes about 15 minutes and needs ImageMagick.
- **`screenshots`** erases one simulator per App Store size, the default
  `iPhone 18 Pro` among them and an iPhone Duo closed and another open, and
  shoots the Bookmarks sheet's featured bookmarks on the live site, at their
  `pictureAt` and with the element sets the web pictures are taken with
  (`scripts/screenshots.sh`, README "Configuration"). `SHOTS=2Sky` retakes
  one whose tiles had not loaded. It shoots the Mac app's window too, opened on
  each bookmark's link at 1280×800 points: the terminal needs Screen Recording,
  and the window must stay uncovered. `PLATFORM=ios` or `macos` takes one
  platform's alone, here and in the listing tasks.
- **`metadata-download`** writes the text every platform shares to
  `metadata/app-info/` and each platform's version to `metadata/ios/<version>/`
  and `metadata/macos/<version>/`, which `metadata-upload` pushes back.
- **`fold`** and **`unfold`** close and open an iPhone Duo simulator, which
  simctl, XCTest and the size classes alone cannot: `scripts/hinge.swift` sends
  DeviceHub's hinge event through private API. Closed, the Duo is a phone's
  width on its cover display; open, an iPad's on its inner one, and still the
  `.phone` idiom, so layout and tests go by size class.
- **`screenshots-upload`** signs in with asc's profile, whose API key needs the
  App Manager role. App Store Connect then checks each file, which took from
  seconds to over 20 minutes a file on 2026-10-08; asc waits 10 minutes
  (`ASC_UPLOAD_TIMEOUT`), and what it uploaded stays, so a run that times out is
  simply run again.
- **`screenshots-download`** gets App Store Connect's re-encoding, not the
  uploaded bytes.

The App Store Connect listing (versions, builds, TestFlight, review) is managed
with the `asc` CLI, whose command catalog is `docs/ASC.md`. The Makefile exports
the app's id, `ASC_APP_ID=1441084766`; asc run directly needs it too, or
`--app 1441084766`. Regenerate the catalog from the repository root with
`asc init --path ios/docs/ASC.md --link=false --force`, since a bare `asc init`
writes to the root and appends to the top-level `AGENTS.md`.

## The worker

- `SATVIS_API` in the launch environment replaces satvis.space:
  `make run API=…`, e.g. a local worker at `http://localhost:8787`
  (`pnpm dev:worker` at the repository root), or a scheme environment variable
  in Xcode. `SATVIS_TIME` (ISO 8601, UTC) pins the clock at that instant and
  pauses it, for screenshots and for checking the lighting. `SATVIS_LINK` opens
  on a link, a whole url or a path with its query (`/ot?tags=OT`), ahead of the
  view a last run left.
- The app never waits on the worker for what a kept copy can show
  (`GroupLoader`, over `GroupRepository`). It ships no catalog: a bundled one is
  weeks out of date by the time most people install, and the first answer
  replaces it anyway.
- Work that grows with the number of satellites stays off the main thread, or
  is done only when its input changes: the GPU buffers are packed by
  `GlobeRenderer.prepare`, `CatalogModel.activeEntries` is kept rather than
  worked out on every read, `PassModel` publishes `PassStore`'s passes only when
  they change, and the station links are rebuilt only when the passes or the
  active satellites change.
- Tags and presets come from the group index, not from the app.

## Parity with the web app

`SatvisKit/Tests/SatvisCoreTests/Fixtures/parity.json`,
`SatvisKit/Tests/SatvisRenderTests/Fixtures/tracking-frames.json` (the axes
CesiumJS's tracking camera holds its offset in), `frame-summaries.json` and
`sweep.json` beside it (the benchmark's figures and sweep tables) and
`SatvisCore/Shared/web-tables.json` are written from the web app's own code by
`pnpm update-parity-fixtures` at the repository root; never edit them by hand.
Their text is en-US: a suite that compares it pins `Formats.locale` with
`.formatsInEnglishUS`, or it fails on a machine in another region. The Swift
held to them follows the web app operation for operation, down to JavaScript's
whole-millisecond Dates: the satrec set up as satellite.js sets it up
(`MeanElements`, `SGP4Propagator`), Cesium's GMST polynomial rather than
satellite.js's `gstime` (`GreenwichHourAngle.swift`), and pass prediction
(`PassFinder`) as `Orbit.ts` does it, step for step. Arithmetic that is right
but not the web app's can fail the parity tests, which hold positions to a
centimetre.

## Gotchas

- **`make test` never exits after a failed test**, nor does the `xcodebuild`
  under it. Watch the output for `** TEST FAILED **` and stop it.
  `Test Suite 'All tests'` also appears once before that, from the package tests
  that run first.
- **An edit made while `xcodebuild` is building can be left out of it**, and
  the UI test then runs the previous build: its failures name lines of the old
  file, and the log lacks steps the source has. `touch` the file and run again.
- **A lazy `List` has no rows off screen**, so a UI test has to scroll a row
  into view before it can find it. The info panel's `FactRow` reads as one
  element labelled `"<label>, <value>"`, not as two texts.
- **On an iPhone Duo opened, XCTest's app-wide gestures and `XCUIScreen.main`
  reach the dark cover display**: `app.swipeUp()` and `app.coordinate(…).tap()`
  do nothing, and the screenshot is black. Gesture on `app.windows.firstMatch`,
  and shoot the screen the app is on, as the screenshot tests do.
- **The Mac app's output to a file is buffered until it exits**, which it does
  not by itself: `SATVIS_BENCHMARK=print` printed nothing until launched with
  `open -n --env NSUnbufferedIO=YES --env SATVIS_BENCHMARK=print --stdout <file>`.
  Its results are also the proof that it draws, since an agent's shell has no
  screen-recording or accessibility access to shoot or drive its window; the
  window must be uncovered, as the globe draws nothing while it is hidden
  (0 frames recorded).
- **A simulator keeps its cached launch screen across reinstalls.** Judge
  launch-screen changes on a simulator that never had the app, or after
  `simctl erase`; the screen shows for ~1.5 s, so record it with
  `simctl io <udid> recordVideo`.
- **An open Xcode rewrites `project.pbxproj`** — it re-sorts entries you added
  by hand. Close the project before editing the file, or expect the churn.
