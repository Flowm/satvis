# App Store listing

Run the following targets from `ios/`. Xcode Cloud numbers, builds and
publishes releases. The Makefile pins `ASC_APP_ID=1441084766` for `asc`,
including when the environment or command line specifies another app.
Use `PLATFORM=ios` or `PLATFORM=macos` to limit a task to one platform.

## Selecting a version

Downloads prefer the newest active draft on each platform, including a
version in review, then the live release. A removed version may still carry
an old live status. Only the current status counts when both are present.
A version available on only one platform is downloaded there.

Validation, upload and release checks use `MARKETING_VERSION` in
`Config/App.xcconfig`. Use `VERSION=2.2` to choose a version explicitly.
`IOS_VERSION` and `MACOS_VERSION` override that choice independently.
For example, `make listing-check IOS_VERSION=2.3 MACOS_VERSION=2.2`
checks different drafts. Uploads require exactly one editable match per
selected platform. A version in review can be downloaded but cannot be
uploaded to.

## Local files and checks

- `make metadata-download` stages both pulls before installing anything.
  Shared app info lives in `metadata/app-info/` and version text in
  `metadata/{ios,macos}/<version>/`. Other versions stay in place.
  Empty pulls go to `build/empty-listing.*/` and leave local drafts intact.
- `make screenshots-download` saves Apple's re-encoded copies under
  `screenshots/app-store/<platform>/<version>/`. An empty set leaves
  the last download intact.
- Downloads move the previous tree, including local edits, into
  `build/previous-metadata.*/` or `build/previous-app-store.*/`.
  `make clean` removes only build caches. Backups and all raw, captioned
  and downloaded shots stay in place.
- `make listing-check` checks the Satvis privacy URL with or without the
  `.html` suffix and runs `asc metadata validate` offline. It then checks
  every expected captioned PNG with `sips`, including both pixel dimensions
  and the absence of an alpha channel. Each upload automatically validates
  its own files first. `make check` tests both workflows with disposable
  fixtures and stubbed Store and simulator commands.
- `make release-check` contacts App Store Connect in read-only mode and
  checks public URLs. It reports both platforms even if one fails.

## Capture and upload

`make screenshots` creates a temporary simulator per iOS display, including
one Duo closed and another open. It deletes only those simulators on exit
and saves the shots under their usual device names. The capture script
opens the featured bookmarks through the showcase proxy, using the element
sets and `pictureAt` times used for the web pictures. The Mac opens each
link in a 1280×800 point window. Keep it uncovered and grant the terminal
Screen Recording access. Use `SHOTS=2Sky` for a retake or `BASE_URL` to
change the site. The script stages new captures separately until every
requested device has a valid captioned file.

`make screenshots-caption` rebuilds captions from `screenshots/raw/` offline.
It leaves the raw files intact and supports the same platform and shot
selection, for example `make screenshots-caption PLATFORM=ios SHOTS="1Globe 2Sky"`.

`scripts/shots.sh` lists the device names, dimensions, display types and
three shots. Keep its names in sync with `satvisUITests/StoreScreenshots.swift`.
Uploads stage just these files. The two Duo screens share one display type.

Preview with `make metadata-upload DRY_RUN=1` or
`make screenshots-upload DRY_RUN=1`. Both contact the Store. Without
`DRY_RUN`, shared app info is pushed once and screenshot upload replaces
each selected set. The API key needs the App Manager role. Apple can take
over 20 minutes to process a file. If `asc` reaches `ASC_UPLOAD_TIMEOUT`,
check which files arrived before repeating a replacement.

See [the asc command catalog](ASC.md). Regenerate it from the repository
root with `asc init --path ios/docs/ASC.md --link=false --force` to keep
the generated files out of the root.
