# Building Opal

You need a Mac with Apple silicon and Xcode 26 or later. You don't need an Apple developer account.

```bash
OPAL_APP_DIR=build/dev OPAL_SIGN_IDENTITY=- ./build.sh
OPAL_APP_DIR=build/dev ./fresh.sh again
```

The first build takes about ten minutes. The second line opens what you built, with its own tabs and settings, so it won't touch a copy of Opal you already use.

Use that command rather than double-clicking the app in `build/dev`. Opened directly, it shares tabs and sign-ins with your everyday Opal.

iCloud sync and automatic updates don't work in a build you make yourself. Both need the app to be signed by its developer.

## Running the tests

```bash
OPAL_PROBE=my-test OPAL_SWITCH_ISOLATE_WEBKIT=1 swift test --filter Bookmark
```

Change `Bookmark` to the part you're working on. Keep the two settings in front: they give the tests a folder of their own, away from your real browser data.

Some tests open windows or need keyboard focus, so leave the Mac alone while they run. A few only pass on the machines they were written for.

## Finding your way around

[docs/architecture.md](docs/architecture.md) is a short map of the code.
