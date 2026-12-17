# Privacy

What Opal keeps on your Mac and what it sends, with the file in the code where you can check each one. The [privacy page](https://opalbrowser.com/privacy) is the shorter version.

There's no account, and Opal has no servers.

## On the Mac

| What | Where it is | Who can read it |
|---|---|---|
| Passwords | The macOS login keychain, as internet-password items that are never marked to sync (`Vault.swift`) | Opal, under its own signature. Any other app triggers the system's permission dialog. |
| History, bookmarks, open tabs, hidden elements | Small JSON files in `~/Library/Application Support/Opal/` (`Opal Dev` for a development build) | You. With an AI provider connected, page titles and hosts go to it for the helpers below. |
| What pages said | The words of each page you visit, in `diary.sqlite` in the same folder, so History finds a page by what it said. Never from a private tab or a page asking for a password | You. With an AI provider connected, short excerpts go to it for the helpers below. Off in Settings › Privacy › History (Remember what pages say). |
| Chats with agents | Each chat and its steps, as files in `chats/` in the same folder | You. |
| What agents remember about you | Markdown files in `memory/` in the same folder, to read, correct or delete in Settings › AI › Memory or in any text editor | You. Off in Settings › AI › Memory. |
| Snippets, and what you paste | Snippets in `snippets.json`. For the offer to keep text you paste often, a SHA-256 digest of each paste into a page's box and its dates, a week, and of text you chose Not Now for, 30 days, in `snippet-pastes.json`; never the words, nothing from a private tab or a password manager's copy | You. Off in Settings › Snippets. |
| Other browsers' history | Read in place, from a copy of each Chromium browser's `History` file, only for a browser you brought in from (or switched on under History from in Settings › Bring In). Never sent anywhere | You. Off per browser in Settings › Bring In. |
| Cookies and site data | WebKit's own store for the app | The sites that set them, as in any browser. |
| Extensions | Unpacked in `~/Library/Application Support/Opal/Extensions/`, their data in WebKit's extension store | Each extension, within the permissions you accepted when adding it. |
| Crash reports | macOS's own, in `~/Library/Logs/DiagnosticReports` | You. Opal sends none. |
| Anything else | Nowhere. | – |

A **private tab** (`⇧⌘N`) has its own cookie jar, leaves nothing behind when it closes, and is invisible to agents: they can't list, read or act in it.

## What Opal sends on its own

Each host sees the network address of a request, as any web host does.

| Host | What, when | Off |
|---|---|---|
| `github.com` | The update feed (`releases/latest/download/appcast.xml` of the releases repository), read every hour (at launch if the last look was over an hour ago), and the new version, downloaded quietly. No system profile (`SoftwareUpdate.swift`) | No switch. |
| `easylist.to`, `raw.githubusercontent.com`, `pgl.yoyo.org` | Eight filter lists, without cookies. A look 30 seconds after launch and about daily; a fetch only when the lists are missing or a week old (`ShieldLists.swift`, `Shield.swift`) | Settings › Privacy › Ad blocker. On by default. |
| The search engine, `www.google.com` by default | What is typed in the field and the language, on each key, without cookies. Not text that reads as an address. Not from a private tab in an ordinary window; a private window does send, unless the field is set to compact (`SearchSuggestions.swift`, `Browser.swift`) | Settings › Field, the row named for the engine (Google Suggestions). On by default. |
| The 47 sites the field knows from the start (`History.known`) | Five seconds after launch, the front page and icon of each one with no kept icon, without cookies (`AppStartup.swift`, `Icons.swift`) | No switch. |
| A site shown without an icon | Its front page and icon: sites the field offers, bookmarks, restored tabs, History rows and learned search sites (`Browser.swift`, `Bookmarks.swift`, `Tab.swift`, `PlaceViews.swift`, `Scopes.swift`) | No switch. |
| `ssl.gstatic.com` | Icons for the Google Docs, Sheets and Slides rows (`QuickActions.swift`) | No switch. |
| Apple and Google, through WebKit | WebKit's fraudulent website warning, which is Apple's code; what it sends is Apple's to describe (`Tab.swift`) | No switch. |
| Apple's Handoff | The address and title of the page in front and the id of its space, offered to your other devices. Never a private tab (`PageContinuity.swift`) | macOS's own Handoff setting. |
| `api.coinbase.com` | Exchange rates, when typed text reads as a currency conversion, once the kept rates are three hours old, and sooner again after a failed fetch. Nothing typed is sent (`Calculator.swift`) | No switch. |
| The connected AI provider | Only with a provider connected in Opal, as you browse: a name for a stretch of History (each page's title, host and 280 characters of its kept text), a folder's name (tab titles), a form's draft (the autofill profile and 1,500 characters of the page), a link preview when the Mac has no model (2,600 characters of the linked page) (`ThreadNamer.swift`, `DayThreads.swift`, `LinkFolders.swift`, `FormDraft.swift`, `LinkSummary.swift`) | Settings › AI › AI in Opal, Off. On by default. |
| `mail.google.com`, Notion | The unread count of a pinned or kept tab, about every minute while Opal is in front, with the site's cookies (`LiveFolders.swift`) | The pin's menu. |
| A live folder's or page watch's site | Fetched again on a timer once one is made (`LiveFolders.swift`, `PageWatches.swift`) | Only with one made. |
| `clients2.google.com` | Every hour, for each installed Web Store extension: its id and version, the processor type and a Chrome version (`ExtensionUpdates.swift`, `ExtensionUpdateRequest.swift`) | Only with an extension installed. |
| A visited page's site | History fetches the page again, without cookies, for its picture (`PlaceViews.swift`, `Diary.swift`) | Remember what pages say. |
| A loaded page's site | Its OpenSearch file, once per site. Never from a private tab (`Scopes.swift`) | No switch. |
| A kept userscript's source | Looked at again for a newer copy (`Userscripts.swift`) | Only with a userscript kept. |

## What goes where you send it

| What | Where it goes |
|---|---|
| Pages, searches, downloads | The sites you open and your search engine, as in any browser. |
| Pages an agent reads | The AI provider you connected in Opal, while it works on your task, under the provider's own terms. An agent never sees a private tab. Agents drive Opal only with Settings › AI › Agents › Let agents use Opal on; it is off by default. |
| Tidy | On a press, each loose tab's title and host, with the names of today's folders, how many tabs each holds and the title and host of up to three. What Tidy sends, in the same place, can add the address's path (left out whole when it looks like it holds a code), or the path with the page's description and up to three headings, read only from pages already open. Never what follows ? or #, nor the rest of a page's text (`TidyPrivacy.swift`, `TidyMetadata.swift`, `TidyTabs.swift`): to Claude or Codex if connected in Opal or signed in on the Mac, otherwise the model on the Mac. Off in Settings › AI › While You Browse (Tidy tabs); it does not follow AI in Opal. |
| Adding an extension | `chromewebstore.google.com` and `clients2.google.com`. |
| The password breach check | Off until turned on. The first five characters of a hash of each password, to `api.pwnedpasswords.com`; never the password (`Leaks.swift`). |

## Sync

Sync is off until you turn it on. It uses your own iCloud, in Apple's private database with encrypted fields. It carries spaces, tabs, folders, split pairs, bookmarks, settings, custom icons, routines and profile names. It never carries passwords, codes, cards, addresses, history, chats or memory (`ICloudKinds` in `ICloudTransport.swift`).

## Left over from before the fork

The browser Opal was [forked from](../FORK.md) checks for updates and counts daily users on its own site. Opal has no address for that site, so neither is ever sent. The code is still here, and this is what it would send:

| Request | When | What it holds |
|---|---|---|
| Update check, `GET /appcast.json` | Never in this build: Opal's updates come from the feed on GitHub above | The build number, the macOS version and which build of Opal is running, Apple silicon or Intel (`b`, `os`, and `arch`: `arm64` or `x86_64`). `channel=nightly` when this Mac takes Nightly updates. `again=1` once the site has answered a check that UTC day. Once after an update couldn't be put in place, why, in one word (`fail`, such as `download` or `readOnly`). |
| Daily count, `POST /api/activity` | Never in this build | `{"id": …, "person": …, "channel": …}`: a random ID for the installation, a random person ID, and the update channel. |

The same goes for that browser's crash reports, feedback, invitations, store, sync server and mail read receipts.
