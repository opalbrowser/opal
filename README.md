<div align="center">
  <img src="docs/assets/opal-icon.png" width="160" alt="Opal's icon">
  <h1>Opal</h1>
  <p><b>A lighter browser for your Mac.</b></p>
  <p>
    <a href="https://github.com/opalbrowser/opal/releases/latest"><img src="https://img.shields.io/badge/download-latest-brightgreen?style=flat-square" alt="Download the latest version"></a>
    <img src="https://img.shields.io/badge/requires-macOS%2015.4%2B%20%C2%B7%20Apple%20silicon-fa4e49?style=flat-square" alt="Requires macOS 15.4 or later on Apple silicon">
    <a href="https://opalbrowser.com"><img src="https://img.shields.io/badge/website-opalbrowser.com-015FBA?style=flat-square" alt="Website"></a>
    <a href="https://opalbrowser.com/release-notes"><img src="https://img.shields.io/badge/release%20notes-read-8A63D2?style=flat-square" alt="Release notes"></a>
    <a href="LICENSE"><img src="https://img.shields.io/badge/license-Apache%202.0-lightgrey?style=flat-square" alt="License: Apache 2.0"></a>
  </p>
</div>

I make Opal on my own, with AI agents, and it's the browser I use every day. Tabs go down the side or along the top, ads are blocked, and the whole app takes 119 MB. You don't make an account, and I don't run any servers.

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/assets/window-dark.webp">
    <img src="docs/assets/window-light.webp" alt="Opal's window in yellow. Tabs run down the left. Yosemite's page and a map of the valley sit side by side.">
  </picture>
</p>

**[Download Opal](https://github.com/opalbrowser/opal/releases/latest)** for macOS 15.4 or later on Apple silicon. It's free, and it's a beta. Open the disk image, drag Opal into Applications, and it updates itself from then on.

## What it does

### Keep the trip planning away from work

Every space has its own color, pinned sites and tabs. Give one its own sign-ins if work and home shouldn't mix.

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/assets/spaces-dark.webp">
    <img src="docs/assets/spaces-light.webp" alt="Three Opal windows, one for each space: Home in peach, Work in blue and Yosemite in yellow.">
  </picture>
</p>

### For people with too many tabs

Press Tidy and the mess becomes a few named folders. Hate it? Undo puts everything back. It needs Apple Intelligence, Claude or Codex to do the sorting.

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/assets/tidy-dark.webp">
    <img src="docs/assets/tidy-light.webp" width="560" alt="The same ten tabs before and after Tidy. Loose at first, then in three folders: Dinner, Headphones and Balcony garden.">
  </picture>
</p>

### Find the tab you already have open

Type a few letters and Opal looks through your open tabs as well as the web, so you don't end up with the same page open four times.

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/assets/field-dark.webp">
    <img src="docs/assets/field-light.webp" alt="Opal's field with headph typed in. Two open tabs about headphones are in the list with the search suggestions.">
  </picture>
</p>

### Peek at a link

Shift-click a link to look at it over the page you're on. Close it and you're back where you were, or keep it as a tab.

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/assets/peek-dark.webp">
    <img src="docs/assets/peek-light.webp" alt="A book's page, The Adventures of Sherlock Holmes, open in Peek on top of the shelf it was picked from.">
  </picture>
</p>

### Give an agent the boring part

Have it look something up in its own tabs, or tell you when a price drops. It uses the AI you already pay for, and it never sees your private tabs.

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/assets/agent-dark.webp">
    <img src="docs/assets/agent-light.webp" alt="A pair of $249 headphones, and next to them an agent that was asked to say when they drop under $200. It's watching the price.">
  </picture>
</p>

### Ads, trackers and cookie banners

Ads and trackers are blocked. Cookie banners get a no, wherever there's a way to say no. If a site breaks, turn either off just for that site. Chrome extensions go in the same menu.

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/assets/blocking-dark.webp">
    <img src="docs/assets/blocking-light.webp" width="700" alt="The menu for a recipe site, with switches for blocking ads and trackers, answering cookie banners, reading mode and more.">
  </picture>
</p>

### Small, because it doesn't pack its own engine

Opal uses WebKit, which is already on your Mac. It's what Safari runs on. Most other browsers bring a whole engine with them.

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/assets/size-dark.webp">
    <img src="docs/assets/size-light.webp" width="700" alt="Size on disk: Opal 119 MB, Zen 618 MB, Chrome 791 MB, Arc 931 MB.">
  </picture>
</p>

<p align="center"><sub>Size on my Mac, December 2026.</sub></p>

## Coming from Arc?

Opal can bring over your spaces, pinned tabs, folders, archive and link rules. It shows you what came across, and you can undo the lot. If your fingers still think they're in Arc, turn on Arc Keys in Settings › Shortcuts.

## What doesn't work

I'd rather you knew now.

- Some Chrome extensions need parts of Chrome that Opal doesn't have.
- There's no version for Intel Macs, Windows or phones.
- Sync goes through your own iCloud and leaves out passwords, history and chats.
- It's a beta made by one person, so it comes as is. I can't promise a fix.

## Build it yourself

You need Xcode 26 or later. You don't need an Apple developer account.

```bash
git clone https://github.com/opalbrowser/opal.git
cd opal
OPAL_APP_DIR=build/dev OPAL_SIGN_IDENTITY=- ./build.sh
OPAL_APP_DIR=build/dev ./fresh.sh again
```

[BUILDING.md](BUILDING.md) has the rest, and [docs/architecture.md](docs/architecture.md) is a map of the code.

## Say hello

Found a bug, or want something? [Open an issue](https://github.com/opalbrowser/opal/issues). I'm not taking pull requests for now, but the code is yours to fork.

## License

[Apache 2.0](LICENSE). Opal is a [fork of Yab](FORK.md) and includes [other people's work](THIRD_PARTY_NOTICES.md) under their own licenses. <!-- brand: keep -->

<sub>The tabs in these pictures are made up and the agent's answer is staged. The headphone shop and the recipe site don't exist. The real pages are from the National Park Service, WebKit and Standard Ebooks, and the map is © OpenStreetMap contributors.</sub>
