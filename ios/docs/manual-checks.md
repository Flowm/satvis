# Native app: manual checks

What the native app's tests cannot hold, by area. Rerun the checks a change
touches and put what each returned in the commit message. The record of the
runs up to 2026-11-15 is `manual-verification.md` in git history
(`git show 780efb01:ios/docs/manual-verification.md`).

## How

- The simulator by default (iPhone 18 Pro, an iPad beside it for layout),
  `SATVIS_TIME` pinned for repeatable light, `SATVIS_LINK` for the view,
  `SATVIS_TEST_CATALOG=1` for the UI tests' fixed catalog. `simctl launch`
  passes them with a `SIMCTL_CHILD_` prefix, to `make run` too:
  `SIMCTL_CHILD_SATVIS_TIME=… SIMCTL_CHILD_SATVIS_LINK='/?…' xcrun simctl launch
  --terminate-running-process booted org.frcy.app.satvis`.
- Motion (flights, menus, the launch): `simctl io <udid> recordVideo`, read a
  frame every 0.1 s (`ffmpeg -i <movie> -vf fps=10 f%03d.png`, Homebrew's).
- Taps sent into the simulator are sometimes dropped: shoot after each one.
- Timing only on an idle Mac: check `sysctl vm.loadavg` first. Under load the
  launch screen alone held 5 s.
- Cost: the iPad mini (`iPdm6`, `iPad14,1`), held with
  `~/.cache/satvis-ipdm6/ipad-lock.sh acquire <you> "<why>"` and released
  after. Build and install a signed Release build:
  `xcodebuild -project satvis.xcodeproj -scheme satvis -configuration Release
  -derivedDataPath build/DeviceData -destination id=<udid>
  -allowProvisioningUpdates build`, then `xcrun devicectl device install app`.
  Alternate old and new builds. The simulator's figures are relative only.
- The benchmark: `xcrun devicectl device process launch --console
  --terminate-existing --device <udid> --environment-variables
  '{"SATVIS_BENCHMARK":"print"}' org.frcy.app.satvis` in the background. The
  report is multi-line JSON; the app stays open after it, so stop it once the
  closing `}` is out (a whole run took under 2 min).
- Pacing, with the panel closed: open the view with `SATVIS_LINK`, wait 25 s,
  run `xcrun devicectl device info processes --device <udid>` (without it
  `xctrace` times out "waiting for device to boot"), then
  `xcrun xctrace record --template 'Animation Hitches' --device <udid>
  --all-processes --time-limit 15s`; the rows of its `displayed-surfaces-interval`
  table over 15 s are the frame rate.

## The globe

- **Drawing.** `make compare` (`scripts/compare.sh`) shoots eight views with
  `BASE` and with the working tree at pinned instants and compares every pixel:
  the 2D map with orbits, Weather's labels, its sensor cones, the limb at dusk,
  the ISS's orbit closing at 12:25, Sentinel-2A tracked with its lines and cone,
  the ISS's model, and the sky at Lauterbrunnen on terrain. A change that should
  not alter them matches in all eight; one that should, look at the shots and
  `build/compare/diff/`. By eye, as a shot cannot: turn the globe slowly, each
  label vanishing with its point at the limb and the cones' rims holding still;
  pinch Sentinel-2A to about 80 m, both lines running through the point, which
  holds its pixel.
- **Terrain.** `?gs=47.4211,10.9853,Zugspitze&layers=VersaTiles&terrain=ReEarth`
  at `SATVIS_TIME=2026-10-04T09:30:00Z`; tap the pin, then the camera button in
  its panel to follow it, and pinch in above the panel (closing the panel ends
  the follow). Two pinches in: relief lit from the sun, no cracks at tile edges,
  no black band along the bottom, no collapse to a coarse tile. At the limit:
  rock from 2 m above it, never black or seen from below. In
  `log show --predicate 'process == "satvis"'`, no 429 from Re:Earth. On
  Natural Earth the Lauterbrunnen cliffs still stand.
- **Tilt.** The same link, untracked: pinch in on the Zugspitze, then two fingers
  dragged up tilt the view about the middle of the screen to the horizon, the
  Alps standing against the sky: no cracks, no black band, never under the
  ground; dragged down, straight down again. Pinched in to the limit, the ground
  a metre away; tilted there, the eye stays over it. With the terrain off, the
  same over the ellipsoid. The globe button flies home straight down; Track and
  back returns to the tilted view. No 429 from Re:Earth.
- **Instrument imagery.** `imagery=` links for METEOSAT-12, TERRA and GOES 19.
  METEOSAT-12's GeoColour over Black Marble pinched in three times and out: no
  base map showing through on the way out, no tiles asked for levels passed.
  8 h back at 600×, the frames follow the clock. Switched off after a zoom, the
  base map alone remains.
- **GeoRing.** `SATVIS_TIME` half an hour after a listed Slot, Map →
  GEO satellites → GeoRing, Day/Night: north up, the base map only
  poleward; another Slot's half hour moves day and night.

## Touch, flights and panels

- **Gestures.** A clockwise twist turns north to the right; a tap on the end of a
  name picks its satellite; a finger held on the globe or a pin opens the globe
  menu at the finger, a drag after the hold does not turn the globe, later taps
  still land, and nothing opens in the sky view.
- **Flights.** Track flies into tracking and the globe button straight home; the
  Lauterbrunnen demo flies into the sky view with no frame jumping and the map
  turning, not rolling.
- **The sky view.** The about page's sky link,
  `?scene=Sky&gs=46.5935,7.9091,Lauterbrunnen&terrain=ReEarth&layers=VersaTiles&stars=DeepStar2K&tags=Active`,
  at 2026-10-04T19:22:00Z: with no drag, the crosshair takes a satellite
  near due south and its card reads its direction and height. Which one moves
  with the day's element sets: METEOSAT-11 at "178° S · 33° up" in October,
  STARLINK-35567 at "177° S · 28° up" on 2026-12-16. The card has four lines on
  a phone, seven on an iPad. Munich at 2026-10-05T17:45:00Z dims what is
  in the Earth's shadow.
- **Undo.** Switch to 2D, then track the ISS: a shake offers "Undo Track", then
  "Undo 2D Map"; a three-finger swipe left undoes and right redoes; with the
  search field typed in, both undo the typing first. On an iPad with a keyboard,
  ⌘Z and ⇧⌘Z do the same, and ⌘ held lists Undo and Redo.
- **Layout**, on a phone and an iPad: the burger and the cross swap in one
  frame; each panel opens beside the column, Satellites too on an iPad; the
  Graphics panel shows whole at the XXL text size; the Map panel's imagery
  names fit; the Instruments table without full names on a phone and with them
  aligned on an iPad.
- **The Passes table's scroll**, which needs CMR's recorded overpasses: a replay
  started from a row, stepped on the replay bar and exited scrolls the table to the
  pass it is at, then back to now; with Reduce Motion it jumps. On a Mac too, with a
  station's table, its Satellite column first, scrolled to now by Past.
- **Custom satellites from a file.** Satellites → Add custom, on the Mac
  Satellite → Add Custom Satellites… too: Open a file takes a `.tle`, `.3le`,
  `.json`, `.csv`, `.xml` and `.kvn` and puts its text in the box. On the Mac, a
  file dragged from the Finder onto the sheet outlines it and does the same,
  dropped on the box too, where it must be the file's text and not its path.
- **Bookmarks' pictures.** Recent pictured from the frame, the demos with the
  site's pictures, both still there on a launch with no network.
- **Launch.** A never-used simulator, launched twice and the second recorded
  (the first, on 2026-11-15, drew nothing behind the shuttle for 5 s): the
  launch screen, the smoke and the shuttle, the globe coming up under the smoke;
  with Reduce Motion, nothing moves.
- **iPhone Duo.** `make fold` and `make unfold` under the running app: closed,
  the column folds; open, it opens as on an iPad. The UI tests on both.
- **The Mac.** `make run-mac`, then the TestFlight build, which runs in the
  sandbox (the location prompt, notifications and its own folders):
  - **Pointer.** Drag, scroll, pinch and twist; clicks, double and triple; a
    right click and a Control-click, each lifted without moving, and a force
    click open the globe menu, which opens as the button lifts; a right drag down
    zooms in and up out, with no menu after it; a middle drag and a Control-drag
    up tilt towards the horizon and down back, the Control-drag with no menu
    after it; a middle click does nothing; on the map and while following a
    satellite the tilt drags do nothing; the globe under the title bar, which
    still drags the window.
  - **Keys.** The arrows, + and -, space and Escape without clicking first. The
    clock deck open at launch, with no focus ring on its timeline and the arrows
    on the globe; a click on the timeline, its ring, then ← and → 10 minutes,
    an hour with Shift, space, and Escape giving the arrows back to the globe; a
    click on the ladder and the arrows a rung, a mouse drag and a wheel notch a
    rung, a click on the globe taking the arrows back. In the sky view, the Sky
    panel's movement note, W, A, S and D along the aim with Shift faster, E and Q
    the eye, the station's coordinates and the link (⇧⌘C) changing once the keys
    stop, not while held.
  - **Menus.** View, Satellite, Time, Bookmarks and Help; Copy Link (⇧⌘C) and
    Bookmarks (⌘B) as a panel. Time's Play and Pause (⌥⌘P), Faster and Slower
    (⌘] and ⌘[) a rung each with the ladder following, greyed at 86,400× and
    −86,400×, and Back to Now (⌘\) putting back the time and the speed, each
    with the deck folded too and none of them taken from the Satellites search
    field while it is typed in. Edit > Undo and Redo, ⌘Z and ⇧⌘Z, after 3D
    Globe → 2D Map and Track: the items read "Undo Track", then "Undo 2D Map"
    and "Redo Track"; in the Find field (⌘F) ⌘Z undoes the typing first, and
    once the field is left no typing comes back. Satellite → Add Custom
    Satellites… opens its sheet. Satvis → About Satvis shows "Version 2.3 (1)"
    under the name in a local build.
  - **Look and words.** Tooltips on the corner's buttons, the column's entries,
    Graphics' Hide UI, the info card's Notify, Track and View the sky, an old
    element set's warning (`SATVIS_TIME` a year back), a Satellites row's orbit
    class and info button, a satellite's pass strip and imagery marks, the
    Instruments tab's bands and imagery button, and the Map panel's imagery
    names. The ISS's model on its Spacecraft tab zoomed by a mouse's wheel and a
    trackpad's scroll begun on it, while a scroll begun on the card's list runs
    on past the model, and "scroll to zoom" under it. Locations' Pick on globe
    banner reading "Choose a spot on the globe for the station".
  - **The window.** No compass or camera in the sky view; GPU use falls to
    nothing when the window is covered; the window, its size and tracking
    restored after quitting; closing it quits.

## The Apple TV

On an Apple TV: a simulator has no touch surface, and the Mac's GPU.

- **The remote on the globe.** A swipe turns it with the finger and runs on, and a new
  touch stops it; a click at the ring's edge is no swipe; a swipe begun on the menu bar
  moves the focus alone. A held side of the ring steps the clock on.
- **The sky view** looks round by swipes, and zooms by the ring.
- **Another remote**: one without a touch surface turns the globe once Select is held.
- **Reading it from a sofa**: the labels, the card and the clock at three metres, and
  nothing cut off at the edges on a TV that overscans.
- **Cost**: the benchmark at each resolution View offers. The automatic one
  (`TVResolution.automatic`) should hold 60 fps in every scene but the active orbits.

## Cost, on the iPad mini

- **The benchmark** before and after any change to drawing or per-frame work.
- **Pacing** with the panel closed: the ISS tracked, Weather idle, the default
  view idle (`/`, about 3.3 fps), all active orbits
  (`/?tags=Active&elements=Point,Orbit`).

## Never checked

Open until someone checks them; remove a line once one has.

- The compass: aiming, its drag hand-back and levelling, on a device.
- Whether a device loses the touches right after the location prompt, as the
  iOS 27 simulator does (`testLooksUpFromWhereTheDeviceIs` retries).
- All active orbits locking to a divisor of the display rate with the
  performance panel closed, on the base and the branch alike: not explained.
- The Apple TV checks above, but for the cost on a 3rd generation (ADR 0025).
- The Mac checks above: an agent's shell cannot drive the Mac app.
- The globe menu on a device: its haptic, a pointer's click-and-hold on an iPad,
  and a second touch within 0.3 s after a 0.6 s hold.
- The launch on a device, an upgrade over the old launch screen, and a touch in
  the first second, which reaches the globe under the black.
