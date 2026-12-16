The opening is adapted from the earlier app in the neighbouring `Pulso` checkout:

- `mac/App/Resources/OnboardingShaders/Waves.metal`: Ray/Flow radiance and bloom.
- `mac/App/Interface/Onboarding/IntroPlayback.swift`: the original pacing keys.
- `mac/App/Resources/OnboardingSounds/arrival-02.m4a`: unchanged Warm analog.

The light is Opal's own, in the stone's fires (`LaunchLightPalette.opal`),
in linear RGB; the earlier app's palette from the Mac's accent remains for
the tests. The browser replaces the earlier app's collected logo: collection is disabled
and the carrier contains emitted light only, without a window-coloured
proxy. The approved handoff runs from audio time 5.36 to 5.66: the ready
native window fades in as the light fades out with the same 300 ms curve.

With the welcome up, the light lands on its stone instead (option 1 of the
website's splash lab, the owner's pick on the brand canvas, 2026-12-09):
`LaunchStoneLanding` finds the welcome mark at rest, the light stays the
window's size but is centered on the stone, and its frame is the stone's
outline (traced from `Icon/Mark.png`), closing from 22 times the stone onto
it from 2.4 s, its edge sharp by 5.1 s. Over the light, the stone's own
picture blooms from its middle (3.9 to 5.2 s) and a lavender glow peaks.
The window comes in under the dimmer from 3.4 s, its stone held back, and
the dimmer lifts off the welcome from 4.3 s. At 5.36 s the welcome's stone
shows on the same pixels, the light leaves on the usual 300 ms, and the
name, the lede and the button come in from there (`WelcomeStage.playFromLight`).
Timings: `LaunchStoneTiming`.
The original 5.56 audio cue still anchors the Ray/Flow pacing, and the
unmodified soundtrack finishes naturally. The first window is reserved
before SwiftUI orders its empty surface, preventing an initial white flash.

Sound SHA-256: `884775ae5fb0424230b78b310141d7353c54affb315ecdfef13cec70262db4bf`.

The animation plays once in the life of a Mac: on the first ordinary
foreground launch, before the welcome, opened from the disk image too (the
window then stays where it opens instead of growing from the image's window),
and never again once it has played (`launchArrivalSeen`) or Opal has been
welcomed. Show Again in Settings (and Help > Welcome…) plays it again before
the welcome. `OPAL_LAUNCH_ARRIVAL=1` still plays it for probes. Tests skip
it unless `OPAL_LAUNCH_ARRIVAL=1` is set. `OPAL_LAUNCH_ARRIVAL=0` skips it in any
launch. Neither override bypasses Reduce Motion or background/headless launch. A focus change, Escape, hiding, closing,
moving or resizing the window cancels it and restores the native window.

Build and native visual acceptance are registered in
`qa/pending/launch-arrival-firstlight.json` for the shared QA batch.

## Disposable arrival preview

`qa/checks/build_launch_arrival_preview.sh` builds the separately identified
`app.opal.browser.launcharrival.dev` app with `OPAL_LAUNCH_PREVIEW=1`. Run the
script through the shared farm queue. The preview bypasses the ordinary
packaged-app cache while retaining the incremental compiler cache.

The signed app includes `OpalLaunchArrivalPreview=true`. Only the combination
of that flag and its dedicated bundle identifier enables the reset: every
process creates a fresh, short test-world name before Store is read, ignores
saved AppKit window state, and opens a 1180 by 780 point window centered on
the display under the pointer (clamped to fit). It skips the welcome overlay
so that only the arrival animation is being reviewed. The normal browser
and ordinary dev app do not enter this mode.

The preview writes `OPAL_LAUNCH_PREVIEW` JSON lines to stderr for placement,
start, reveal, finish, geometry changes and cancellation reasons. A successful
full reveal needs placed/start/reveal/finish with unchanged window frames;
a centered final window alone is insufficient acceptance.
