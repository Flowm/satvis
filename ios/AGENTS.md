# Native Satvis app

SwiftUI, Swift 6 with MainActor default isolation in the app target. Use
Xcode 27.2 and its formatter as CI does. One target supports iOS 26+ and
macOS 26+ on Apple silicon (ADR 0017), a second, `satvisTV`, tvOS 27+ (ADR 0025).
Xcode Cloud publishes releases.

## Before editing

Read [architecture](docs/architecture.md) before locating, adding or moving
files or changing behavior. Read the relevant [ADRs](../docs/adr/).

- `SatvisKit/` contains `SatvisCore` for propagation and web parity,
  `SatvisData` for the worker and disk cache, and `SatvisRender` for Metal.
  Keep C++ behind the SGP4 and Draco bridges and Vallado's sources verbatim.
- Shared views and models live by feature under `satvis/`. Platform-only
  files stay in `iOS/` and `macOS/`. Route equivalent platform calls through
  `Platform.swift`. Xcode synchronizes `satvis/` and `satvisUITests/` from
  disk. Edit the project for new package products. Keep build settings
  and versions in `Config/*.xcconfig`.
- Use cached data immediately. Tags and presets come from the group index.
  Keep satellite-scale work off the main thread or update only when inputs
  change. Regenerate parity fixtures and web tables from the repository
  root with `pnpm update-parity-fixtures`. Never hand-edit them.
- `satvisTV/` has the Apple TV's views. It compiles the files of `satvis/` that the
  project's exception set for `satvisTV` lists: add a file there when a listed one
  starts to need it, and fence off what tvOS lacks with `#if !os(tvOS)`.

## Verification

Run `make help` in `ios/`. Use `make check` for CI checks and `make test-ios`
and `make test-tv` for offline UI tests. `make test` runs package tests first, then UI tests.
Stop a hung test run after `** TEST FAILED **`. See
[development](docs/development.md) for individual suites, launch settings,
web parity, Duo gestures and troubleshooting.

After changes to drawing or touch behavior, run the relevant
[manual checks](docs/manual-checks.md) and report results in the commit
message. Add a brief check there only for behavior automated tests cannot cover.

Read the [listing guide](docs/listing.md) before working with the Store.
`make listing-check` validates local metadata and screenshots offline.
`make release-check` is read-only and needs Store access.
