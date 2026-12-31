# Developing the native app

Use Xcode 27.2 for the compiler and formatter that CI runs. Xcode 26 rejects
some of the Swift used here. The iOS 27.1 SDK or later lets the app fill
both iPhone Duo screens edge to edge.

## Running and testing

Run `make help` in `ios/` for targets and variables. `make run` leaves the
simulator window closed. Use `make logs` to follow the app.

Run `pnpm ci` at the repository root to install the web dependencies.
`make check` in `ios/` runs Swift lint, package tests, offline Store script
tests and the web parity check. It compiles the iOS app and UI tests for a
generic simulator, the same for Apple TV, and builds the Mac app. It needs no simulator or Store
credentials. GitHub Actions uses this command. No CI runs the UI tests:
Xcode Cloud only archives both platforms for TestFlight, so run `make test`
before a release.

`make test-kit` runs the package tests on macOS. `make test-ios` runs the
simulator suites in `satvisUITests/`. `make test` runs both in that order.
The feature suites inherit `SatvisTestCase`'s
launch, navigation and wait helpers. They run a Debug build against
`TestCatalog.swift` with the worker unreachable. The separate
`StoreScreenshots` suite skips capture outside `scripts/screenshots.sh`.

For example, to run just the bookmark tests on the default phone, use

```sh
xcodebuild -project satvis.xcodeproj -scheme satvis -derivedDataPath build/DerivedData \
  -destination "id=$(scripts/simulator-udid.sh 'iPhone 18 Pro' 'iOS 27.2')" \
  CODE_SIGNING_ALLOWED=NO -only-testing:satvisUITests/BookmarkTests test
```

`make compare` builds `BASE` in a scratch worktree and compares eight
views pixel by pixel with the current build. Allow about 15 minutes and
install ImageMagick first. See [Drawing](manual-checks.md#the-globe).

`make fold` and `make unfold` change the Duo hinge through DeviceHub's
private event API in `scripts/hinge.swift`. The open Duo has a regular
width and still reports the phone idiom. Use size classes for layout.

## The Apple TV app

`make run-tv` and `make test-tv` need the tvOS simulator runtime
(`xcodebuild -downloadPlatform tvOS`). `satvisTVUITests/` presses the remote's
buttons through `XCUIRemote`; `SatvisTVTestCase` moves the focus and waits for it.
A swipe over the touch surface cannot be sent to a simulator, only to an Apple TV.
In the Simulator's window the arrow keys are the ring, Return is Select and Escape
is Back. On the test catalog the app keeps its settings apart, emptied as each launch
starts (`UserDefaults.app`), so a test finds and leaves none.

To measure an Apple TV, run the benchmark from View, or from the Mac with a Release build:

```sh
xcrun devicectl device process launch --console --terminate-existing --device <name> \
  --environment-variables '{"SATVIS_BENCHMARK":"print","SATVIS_LINK":"/?pixelratio=3.5"}' org.frcy.app.satvis
```

`pixelratio` is 1.75 for 1080p, 2.33 for 1440p and 3.5 for 4K, `native` for the device's
own choice. The report's `device_drawable_pixels` says what was drawn. `SATVIS_SWEEP`
runs a sweep.

`devicectl device capture screenshot` works too, but not on the sky with every active
satellite, whose 4K picture takes its process past its memory limit.

After a change to `satvis/AppIcon.icon`, run `swift scripts/tv-icon.swift` in `ios/`.

## Worker and launch settings

- Start a local worker with `pnpm dev:worker` at the repository root.
  Use `make run API=http://localhost:8787` or set `SATVIS_API` in Xcode.
- `SATVIS_TIME` freezes the clock at an ISO 8601 UTC instant. Use it for
  screenshots or lighting checks. `SATVIS_LINK` opens a URL or a path with
  a query such as `/ot?tags=OT` in place of the last session.
- The app ships without a catalog because a bundled copy would age before
  installation. `GroupLoader` displays cached results from `GroupRepository`
  while fetching updates. The group index supplies tags and presets.
- Keep work proportional to the satellite count off the main thread or
  run it only when inputs change. `GlobeRenderer.prepare` packs GPU buffers,
  `CatalogModel` caches active entries, and `PassModel` publishes changed
  predictions. Station links update when the passes or active satellites change.

## Parity with the web app

Run `pnpm update-parity-fixtures --check` at the repository root to compare
all generated files in memory, leaving local edits intact.
Use `pnpm update-parity-fixtures` to regenerate
`SatvisCoreTests/Fixtures/parity.json`, the render tests' camera and
benchmark fixtures (`tracking-frames.json`, `frame-summaries.json` and
`sweep.json`), and `SatvisCore/Shared/web-tables.json`. Use
`.formatsInEnglishUS` to pin `Formats.locale` when comparing their text.

The tests hold positions to a centimetre. Match the web app's order of
operations and JavaScript's whole-millisecond dates. Check satellite.js's
satrec initialization in `MeanElements` and `SGP4Propagator`, Cesium's GMST
polynomial in `GreenwichHourAngle.swift`, and the steps in `Orbit.ts`
when changing `PassFinder`.

## Troubleshooting

- **Test run hangs.** Stop `make test` or `xcodebuild` after
  `** TEST FAILED **`. The package suite also prints `Test Suite 'All tests'`
  before UI testing starts. If the runner exits with SIGTERM or another app
  takes the foreground, check for other runs on the same simulator.
- **Failures point to old source lines.** Edits during a build can miss it.
  Touch the file and rebuild before testing again.
- **XCTest cannot find a row.** Scroll a lazy list to bring the row into
  existence. A `FactRow` exposes one element labelled `"<label>, <value>"`.
- **Gestures or screenshots fail on an open Duo.** App-wide gestures and
  `XCUIScreen.main` reach the dark cover. Gesture on `app.windows.firstMatch`
  and choose the screen matching the window as `StoreScreenshots` does.
- **A sheet's Close or More is missing on a closed Duo.** Its toolbar sits in
  a column beside the sheet, outside the navigation bar. Find it with
  `toolbarButton`. A row hanging off the window's edge fails `isHittable`
  instead of answering false, which a list on an open Duo can leave.
- **A test that undoes by shaking stops at a tip.** A simulator's first shake
  shows the three-finger gesture tip, which holds the undo until dismissed.
- **Mac benchmark output is missing.** AppKit buffers output until exit.
  Use `open -n --env NSUnbufferedIO=YES --env SATVIS_BENCHMARK=print --stdout <file> <app>`.
  Keep the window uncovered so the globe draws frames. The benchmark can
  confirm drawing in a shell without Screen Recording or Accessibility access.
- **The simulator shows an old launch screen.** Reinstalls keep the cached
  screen. Use a fresh simulator for launch checks. The screen lasts about
  1.5 seconds, so record the launch to inspect it.
- **Unexpected project edits.** Xcode reorders entries in `project.pbxproj`.
  Close the project before manually editing that file.
