---
status: accepted
---

# An Apple TV app of its own, over the shared session and globe

satvis 2.3 adds Apple TV. ADR 0017 left it for a target of its own, as its input is a
remote and focus. The globe, the data and the models are the iPhone's; the views over
them are new.

## Decision

**A second target, `satvisTV`, with the iPhone's bundle id**, so one purchase covers
all four devices. Its views, icon and Info.plist are in `ios/satvisTV/`.

**The models are shared by target membership, not moved into SatvisKit.** ADR 0017
expected the move. Trying it out changed the choice: `Session` and the models under it
would need a public interface of thousands of lines that only the two apps use, and
PostHog would become a dependency of the package and its tests. Instead the target
compiles the files it needs from `satvis/`, listed in the project's exception set for
that folder. A new file there is not in the TV app until it is added to the list, so
the TV build, which `make check` runs, fails when a shared file starts to need one.

**tvOS 27.** It is the first version without the Apple TV HD (A8) and the first Apple
TV 4K (A10X), whose GPUs have no tile shaders, which the renderer draws with.

**The globe takes the remote, or the menu does, never both.** On the globe a swipe
turns it, the ring's top and bottom zoom, its sides step the clock by ten minutes, and
Select opens what is under a reticle in the middle. Back brings the menu bar, where the
focus engine works as anywhere on a TV. Two alternatives lost: a pointer moved by
swipes, which tvOS has no notion of and which leaves nothing to turn the globe with, and
a focusable view for each satellite, which 17,000 satellites rule out. Holding Select
has the ring turn the globe instead, for a remote without a touch surface.

**Laid out 1,097 points wide and scaled up 1.75 times.** The renderer's labels, points
and pick distances are sized for a phone in the hand. On a smaller stage they all grow
together with no change to the renderer.

**Drawn at the resolution each Apple TV's GPU manages, not always the screen's**
(`TVResolution`): 1080p on the 2nd generation (A12), 1440p on the 3rd (A15), 4K on the
4th (A19), which the system scales up. A frame's cost is nearly all by the pixel. An
iPad mini, with the 3rd generation's chip, takes 3.3 to 7.1 ms of GPU over the benchmark's
scenes at 3.4 megapixels, so up to 8 ms at 1440p and 17.5 at 4K, past the 16.7 ms of a
frame. The View panel sets another, kept in links as `pixelratio`. These are estimates
until the benchmark has run on each. Two alternatives wait for that: MetalFX's spatial
scaler, which tvOS has from 27.2, and drawing at 4K only while the camera is still, when
the frames are paced and the GPU has time to spare.

## Consequences

- **What a TV has not**: pass alerts, as its notifications carry only a badge; sharing,
  the clipboard and a browser, so a link shows as a code to scan; a compass and a
  camera; the entry of custom satellites; a benchmark report to copy, so each run prints it.
- **Storage**: tvOS lets an app write to Caches alone, which the system may empty while
  the app is not running, and 500 KB of defaults. What is fetched is fetched again. The
  ground stations and settings are in the defaults and stay. The user's own bookmarks,
  which are files, are left out: the TV has the featured ones, as Scenes. Syncing them
  through iCloud would reopen ADR 0009's decision against it.
- A swipe cannot be sent to the simulator, so turning the globe by one, and what a frame
  costs, are checked on an Apple TV by hand (`ios/docs/manual-checks.md`).
