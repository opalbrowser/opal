# A map of the code

Opal is a Swift app. SwiftUI draws most of it, AppKit handles what SwiftUI can't, and WebKit shows the pages.

## Folders

| Folder | What's in it |
|---|---|
| `Sources/Opal` | The app itself |
| `Sources/OpalDesign` | Colors, type, spacing, motion and buttons |
| `Sources/OpalStore` | Saving things: files, settings, the keychain |
| `Sources/MailCore` | The mail engine, for Gmail and IMAP |
| `Sources/SyncKit` | Merging changes from several Macs |
| `Resources` | Scripts that run in pages, icons, translations |
| `Skills` | Instructions that help the agent use particular sites |
| `Tests` | The tests |
| `evals` | Scripts that drive a running copy of the app |
| `OpalCore` | Chromium support from before the fork. The app doesn't use it |

## Where to start

`Sources/Opal` is one flat folder, and file names that start the same belong together.

| To change | Start with |
|---|---|
| Windows, spaces and tabs | `Browser.swift`, then `Tab.swift` |
| The address field | `Query.swift` and the `Field` files |
| The sidebar | the `Column`, `Space` and `Folder` files |
| Settings | the `Settings` files |
| Ad blocking | the `Shield` files |
| Extensions | the `Extension` files |
| Agents and chats | the `Agent` and `Chat` files |
| iCloud sync | `SyncCenter.swift` and `ICloudTransport.swift` |
| How a web page is shown | `WebKitPage.swift` and `PageView.swift` |

Comments in the code sometimes mention a page in `docs/` that isn't here. Those are working notes, and the code doesn't need them.
