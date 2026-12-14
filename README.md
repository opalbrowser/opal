<div align="center">
  <img src="docs/assets/opal-icon.png" width="96" alt="Opal's icon">
  <h1>Opal</h1>
  <p>A lighter browser for your Mac.</p>
  <p>
    <a href="https://github.com/opalbrowser/opal/releases/latest">Download</a> ·
    <a href="https://opalbrowser.com">Website</a> ·
    <a href="https://opalbrowser.com/release-notes">Release notes</a> ·
    <a href="#build-it">Build it</a>
  </p>
  <p>macOS 15.4 or later · Apple silicon · Public beta</p>
</div>

<img src="docs/assets/opal-window.png" alt="Opal's window: tabs down the left, a product page in the middle, and on the right an agent's chat that is watching the price and will say when it drops under $200.">

Opal is a Mac browser built on WebKit, the engine Safari uses. It blocks ads and trackers, runs Chrome extensions, and takes 132 MB on disk. There's no account to make, and Opal has no servers of its own.

### Tabs and spaces

Tabs run along the top or down the side. Each space has its own color and pinned sites, and its own sign-ins when you want them kept apart.

### Tidy and the Library

Tidy sorts open tabs into folders by topic or task, and Undo puts them back. The Library holds your archive, history, downloads and media in one place.

### The agent

An AI agent can work in a tab of its own, on the AI provider you already pay for. Agents never see a private tab.

### Extensions and blocking

Chrome extensions run in Opal, with a separate set for each profile. Ads and trackers are blocked before they load, and cookie banners are turned down for you.

## Coming from Arc

One import brings your spaces, pinned tabs, folders, archive and link rules, lists what came across, and can be undone. Arc Keys, in Settings › Shortcuts, puts Arc's shortcuts on the same keys. Peek, Split View and Picture in Picture are here too.

## Size

| Opal | Arc | Chrome |
|---|---|---|
| 132 MB | 849 MB | 1.5 GB |

Measured with `du -sh` on one Mac: Opal 0.19.3 on December 14, 2026, Arc and Chrome on December 8, 2026.

## Not there yet

- Opal runs only on Macs with Apple silicon and macOS 15.4 or later.
- Sync between your Macs goes through your own iCloud. Passwords, history and chats stay on each Mac.
- Some Chrome extensions need parts of Chrome that WebKit doesn't have.

## A personal project

One person makes Opal, working with AI agents. It's a public beta: free to download and try, offered as is, with no guarantees. If you want something changed, the source is here to fork.

## Download

Get the latest version from [Releases](https://github.com/opalbrowser/opal/releases/latest), open the disk image and drag Opal into Applications. After that, Opal updates itself.

## Build it

On a Mac with Xcode 26 or later:

```bash
git clone https://github.com/opalbrowser/opal.git
cd opal
OPAL_APP_DIR=build/dev OPAL_SIGN_IDENTITY=- ./build.sh
open build/dev/Opal.app
```

The build is signed ad hoc, so you need no Apple developer account. [BUILDING.md](BUILDING.md) covers the tests, and [docs/architecture.md](docs/architecture.md) is a map of the code.

Each release adds one commit to `main`, tagged with its version: the source that release was built from. Development between releases happens in a private repository.

## Feedback

Report a bug or ask for something in [Issues](https://github.com/opalbrowser/opal/issues). There's no promise of a reply or a fix, and pull requests aren't taken for now.

## License

Opal is licensed under the Apache License 2.0: see [LICENSE](LICENSE) and [NOTICE](NOTICE). It is a fork of [Yab](https://github.com/yetanotherbrowser/yab), not affiliated with it, and [FORK.md](FORK.md) says what differs. The other software Opal includes is listed, with its license, in [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).
