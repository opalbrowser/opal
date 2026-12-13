# Third-party notices

Opal includes software from the following projects, under the licenses below.

## Ionicons

https://github.com/ionic-team/ionicons. Twenty-five space icon drawings in
Sources/Opal/SpaceIconArt.swift are Ionicons glyphs, drawn from ionicons.ttf.

```
The MIT License (MIT)

Copyright (c) 2015-present Ionic (http://ionic.io/)

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in
all copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN
THE SOFTWARE.
```

## Central Icon System

https://centralicons.com/. Copyright David & Storm GbR, iconists. Yab's
interface icons are drawn from the Central Icon System under Yab's owner's
purchased license, which does not allow reusing them outside Yab. Opal's Mac app does not use them: `Sources/OpalDesign/Glyphs.swift`,
`Sources/Opal/IconMarks.swift` and `Sources/Opal/SpaceIconArt.swift` draw
Apple's SF Symbols in their place. The copies upstream keeps for its phone
apps (`Phone/Resources/Icons/`, `Phone/Sources/Design/*.xcassets`,
`Android/scripts/glyphs-central.json`, `OpalGlyphs.kt`) are still in this
tree, unbuilt and unused, and are not covered by the Apache License; they
must be removed before this tree is published (FORK.md).

---

## Yab (original source)

```
MIT License

Copyright (c) 2026 Office Commun

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
```

`covers` and `fewest` in `Sources/Opal/ExtensionPatterns.swift` and the
reading and giving back of `chrome.storage.session` in
`Sources/Opal/ExtensionSession.swift` are taken
from Search by Office Commun, the same source under the same license.

---

## Search: cookie restoration, extension updates and native host ownership

Sources/Opal/SessionCookieRestore.swift adapts the missing-cookie and
conflicting domain/path policy from Search's Sources/Search/SessionCookies.swift.
Sources/Opal/ExtensionUpdateRequest.swift adapts Chrome's update-query form
from Search's Sources/Search/Crx.swift.
Sources/Opal/ExtensionUpdateFiles.swift adapts atomic folder installation and
swapping from Search's Sources/Search/ExtensionFiles.swift.
The native process ownership checks in Sources/Opal/ExtensionNative.swift and
the synthetic lifecycle tests adapt Search's native messaging scenarios.
Copyright (c) 2026 Office Commun, under the MIT License printed above for Yab.
The native fixture also retains the complete notice at
Tests/Fixtures/NativeHostLifecycle/LICENSE.Search.

---

## Search and the earlier Opal: input, privacy and test isolation

https://github.com/driceroland/Search. Secure input ownership and IME Return
handling in Sources/Opal/SecureInput.swift and CompositionReturn.swift adapt
Search's policies, with Opal's focus, key-release and Library-shortcut fixes.
The credential URL, private-download and page-close policies adapt the same
Search lineage. Copyright (c) 2026 Office Commun, under the MIT License
printed above for Yab. The helper files retain their complete notices.

docs/TESTING.md, Tests/run-ci-tests.py and Tests/CIRunner/test_plan.py adapt
the earlier Opal's checkpoint, isolation and sharding policy, with Opal's mixed XCTest and
Swift Testing discovery, strict result admission and process-group cleanup.
Copyright (c) 2026 Office Commun, under that same MIT License.

## Yab PR 1265: nonblocking helper input

https://github.com/yetanotherbrowser/yab/pull/1265 by NikAtNight, source commit
206029994354c597623adce377c5033d80de02d3 from https://github.com/NikAtNight/yab.
Sources/Opal/NonBlockingPipeWriter.swift and WarmClaude.swift adapt its bounded
nonblocking stdin approach, with Opal's consent-generation admission,
per-request deadlines and process-generation ownership fixes. Apache License,
Version 2.0, included in LICENSE and in the app's Resources/License.txt.
The source's NOTICE is identical to this repository's NOTICE, included in
the app's Resources/Notice.txt.

## Lilo

https://github.com/Alexays/Lilo. `ExtensionPatterns.wholeHost` in
`Sources/Opal/ExtensionPatterns.swift` follows Lilo's
`ExtensionAccess.outermost`, and the checks in
`Tests/OpalTests/ExtensionScriptCopiesTests.swift` follow two entries of its
`docs/WEBKIT-GAPS.md` (24 and 99).

```
MIT License

Copyright (c) 2026 Alexis Rouillard

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
```

---

## The earlier Opal and Search

The earlier Opal (search-browser), and Search
(https://github.com/driceroland/Search), both of Yab's lineage. The Library's
shell (Sources/Opal/LibraryState.swift, LibraryPanel.swift,
LibraryParts.swift, LibraryKeys.swift), its Archive section
(Sources/Opal/LibraryArchive.swift), parts of the archive store
(Sources/Opal/TabArchive.swift: `trimmed`, the rows of one space or every
space, `listed(matching:now:)`, `clear(since:)`, no address with a name or
password in it), the weekday headings of Sources/Opal/LibraryDays.swift, its
Media section (Sources/Opal/LibraryMedia.swift, LibraryMediaModel.swift,
from the earlier Opal's LibraryMedia.swift), its Spaces section
(Sources/Opal/LibrarySpaces.swift, LibrarySpacesModel.swift, from the earlier Opal's
LibrarySpaces.swift and Search's SpacesSpread.swift), its
History and Downloads sections (Sources/Opal/LibraryHistoryModel.swift: the
filter by when and its start, the orders, `rows` and `grouped`;
LibraryDownloadsModel.swift: a file's kind by its name's extension,
`matches` and `kept`; LibraryHistory.swift and LibraryDownloads.swift, the
sections drawn after the Archive's), and the tests adapted with them
(Tests/OpalTests/TabArchiveTests.swift, LibraryDaysTests.swift,
LibraryHistoryModelTests.swift, LibraryDownloadsModelTests.swift) are ported
from them. Copyright (c) 2026 Office Commun, under the MIT License as
printed above for Yab. The app icon and the mark are drawn by
scripts/opal/StoneArt.swift, the owner's own from Opal; the writer of the
icon's Icon Composer documents (scripts/opal/make-icon.swift) is adapted from
Search's Icon/icon.swift, under that same MIT License.

---

## Lilo

https://github.com/Alexays/Lilo. The archive store
(Sources/Opal/TabArchive.swift: the entry, thirty days, one coalesced save
per main-thread turn on a serial queue, the wait for the disk at quit, an
unreadable file set aside) is ported from Lilo/Tabs/TabArchive.swift, and
tests in Tests/OpalTests/TabArchiveTests.swift are adapted from
LiloTests/Tabs/TabArchiveTests.swift.

```
MIT License

Copyright (c) 2026 Alexis Rouillard

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
```

---

## Vane

https://github.com/notnaki/vane. The archive's search and where a tab goes
back (Sources/Opal/TabArchive.swift: `matches`, `restoreTarget`, optional
fields so an older file still decodes; from Sources/Vane/LibraryWindow.swift
and Archive.swift), the day and month headings
(Sources/Opal/LibraryDays.swift: `bucket`, `bucketKey`, `daysBack`,
`grouped`, the kept formatters; from LibraryWindow.swift and
HistoryWindow.swift), the search of History's rows and the line under a
download's name (Sources/Opal/LibraryHistoryModel.swift: `matches`;
LibraryDownloadsModel.swift: `describe`, `kindName`, `bare`; from
LibraryWindow.swift), and the checks adapted with them in
Tests/OpalTests/TabArchiveTests.swift, LibraryDaysTests.swift,
LibraryHistoryModelTests.swift and LibraryDownloadsModelTests.swift.

```
MIT License

Copyright (c) 2026 Nuh Naci Kusculu

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
```

---

## Cra

https://github.com/VictorKildahl/cra. One row per downloaded file and how
far a download has got in words (Sources/Opal/LibraryDownloadsModel.swift:
`newestPerPath`, `kept`, `progress`, `bytes`; from
Packages/CraCore/Sources/CraCore/DownloadList.swift and DownloadRow.swift),
and the checks adapted with them in
Tests/OpalTests/LibraryDownloadsModelTests.swift, from
Packages/CraCore/Tests/CraCoreTests/DownloadListTests.swift.

Also from Cra, how the Library follows two fingers in and out: the reveal,
the rubber band, the release rule, the spring and the panel's width on the
way (Sources/Opal/LibrarySwipe.swift; from
Packages/CraCore/Sources/CraCore/LibrarySwipe.swift), its header carrying
Cra's license in full.

Also from Cra, how Arc's link rules and archive are read and brought in: the shape of `StorableLinkRouting.json` and how Arc
compares a rule's text (Sources/Opal/ArcImportRoutes.swift: `read`, `rule`,
`destination`, `normalized`, `page`; from
Sources/Cra/Services/Import/Importers.swift and
Packages/CraCore/Sources/CraCore/LinkRouting.swift), the shape of
`StorableArchiveItems.json` (Sources/Opal/ArcImportArchive.swift: `read`;
from Importers.swift), a report per kind of item with what was left out
beside its reason (Sources/Opal/ArcImportReport.swift: `ImportReport`; from
Packages/CraCore/Sources/CraCore/ImportReport.swift), and the made-up Arc
files the checks read (Tests/OpalTests/ArcImportFixture.swift,
ArcImportRoutesTests.swift and ArcImportArchiveTests.swift; shaped as
Tests/Fixtures/Arc/StorableLinkRouting.json and StorableArchiveItems.json).

```
MIT License

Copyright (c) 2026 Victor Kildahl

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
```

---

## Lean

https://github.com/DeepanshuMishraa/lean. The YouTube ad script (Sources/Opal/YouTube.swift)
and the YouTube entries of the ad blocker's built-in list (Shield.swift) are
adapted from Lean's PageScripts.swift and ContentBlocker.swift.

```
MIT License

Copyright (c) 2026 Deepanshu Mishra

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
```

---

## BIN List Data

https://github.com/venelinkochev/bin-list-data. The card issuer table
(Resources/bins.dat, read by Sources/Opal/Bins.swift) is packed from its
bin-list-data.csv: each BIN's issuer, card level and type, with issuer names
shortened. Licensed under the Creative Commons Attribution 4.0 International
License, https://creativecommons.org/licenses/by/4.0/.

---

## Unicode CLDR

https://github.com/unicode-org/cldr-json. Emoji's words (Resources/emoji.dat,
read by Sources/Opal/EmojiMeaning.swift) are packed by Resources/emoji-pack.py
from CLDR's English emoji annotations, release 48.2. Change Icon's emoji
(Resources/emoji-groups.dat, read by Sources/Opal/IconPicker.swift) are
packed by Resources/emoji-groups-pack.py from Unicode's emoji-test.txt,
version 18.0. Copyright © 1991-2026 Unicode, Inc. Licensed under the Unicode
License v3, https://www.unicode.org/license.txt.

---

## Caveat

https://github.com/googlefonts/caveat. The hand an update's note is written in
(Resources/Caveat.ttf, read by Sources/Opal/UpdateDoodle.swift), and the pen's
note in Opal for iPhone's first run (Phone/Sources/Design/Caveat.ttf, read by
Phone/Sources/Welcome/FirstRun.swift), is Caveat's variable font as Google
Fonts publishes it, unchanged.

```
Copyright 2014 The Caveat Project Authors (https://github.com/googlefonts/caveat)

This Font Software is licensed under the SIL Open Font License, Version 1.1.
This license is copied below, and is also available with a FAQ at:
http://scripts.sil.org/OFL


-----------------------------------------------------------
SIL OPEN FONT LICENSE Version 1.1 - 26 February 2007
-----------------------------------------------------------

PREAMBLE
The goals of the Open Font License (OFL) are to stimulate worldwide
development of collaborative font projects, to support the font creation
efforts of academic and linguistic communities, and to provide a free and
open framework in which fonts may be shared and improved in partnership
with others.

The OFL allows the licensed fonts to be used, studied, modified and
redistributed freely as long as they are not sold by themselves. The
fonts, including any derivative works, can be bundled, embedded, 
redistributed and/or sold with any software provided that any reserved
names are not used by derivative works. The fonts and derivatives,
however, cannot be released under any other type of license. The
requirement for fonts to remain under this license does not apply
to any document created using the fonts or their derivatives.

DEFINITIONS
"Font Software" refers to the set of files released by the Copyright
Holder(s) under this license and clearly marked as such. This may
include source files, build scripts and documentation.

"Reserved Font Name" refers to any names specified as such after the
copyright statement(s).

"Original Version" refers to the collection of Font Software components as
distributed by the Copyright Holder(s).

"Modified Version" refers to any derivative made by adding to, deleting,
or substituting -- in part or in whole -- any of the components of the
Original Version, by changing formats or by porting the Font Software to a
new environment.

"Author" refers to any designer, engineer, programmer, technical
writer or other person who contributed to the Font Software.

PERMISSION & CONDITIONS
Permission is hereby granted, free of charge, to any person obtaining
a copy of the Font Software, to use, study, copy, merge, embed, modify,
redistribute, and sell modified and unmodified copies of the Font
Software, subject to the following conditions:

1) Neither the Font Software nor any of its individual components,
in Original or Modified Versions, may be sold by itself.

2) Original or Modified Versions of the Font Software may be bundled,
redistributed and/or sold with any software, provided that each copy
contains the above copyright notice and this license. These can be
included either as stand-alone text files, human-readable headers or
in the appropriate machine-readable metadata fields within text or
binary files as long as those fields can be easily viewed by the user.

3) No Modified Version of the Font Software may use the Reserved Font
Name(s) unless explicit written permission is granted by the corresponding
Copyright Holder. This restriction only applies to the primary font name as
presented to the users.

4) The name(s) of the Copyright Holder(s) or the Author(s) of the Font
Software shall not be used to promote, endorse or advertise any
Modified Version, except to acknowledge the contribution(s) of the
Copyright Holder(s) and the Author(s) or with their explicit written
permission.

5) The Font Software, modified or unmodified, in part or in whole,
must be distributed entirely under this license, and must not be
distributed under any other license. The requirement for fonts to
remain under this license does not apply to any document created
using the Font Software.

TERMINATION
This license becomes null and void if any of the above conditions are
not met.

DISCLAIMER
THE FONT SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND,
EXPRESS OR IMPLIED, INCLUDING BUT NOT LIMITED TO ANY WARRANTIES OF
MERCHANTABILITY, FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT
OF COPYRIGHT, PATENT, TRADEMARK, OR OTHER RIGHT. IN NO EVENT SHALL THE
COPYRIGHT HOLDER BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER LIABILITY,
INCLUDING ANY GENERAL, SPECIAL, INDIRECT, INCIDENTAL, OR CONSEQUENTIAL
DAMAGES, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING
FROM, OUT OF THE USE OR INABILITY TO USE THE FONT SOFTWARE OR FROM
OTHER DEALINGS IN THE FONT SOFTWARE.
```


## GRDB.swift

History's database (`Sources/DiaryStore`) is opened, migrated and observed
through GRDB.swift 7.12.1, a Swift package.
https://github.com/groue/GRDB.swift

```
MIT License

Copyright (C) 2015-2025 Gwendal Roué

Permission is hereby granted, free of charge, to any person obtaining a copy of this software and associated documentation files (the "Software"), to deal in the Software without restriction, including without limitation the rights to use, copy, modify, merge, publish, distribute, sublicense, and/or sell copies of the Software, and to permit persons to whom the Software is furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY, FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM, OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE SOFTWARE.
```

## Dark Reader

Dark pages use Dark Reader's engine (the npm package `darkreader`) and its
site lists (`dynamic-theme-fixes.config`, `dark-sites.config`).
https://github.com/darkreader/darkreader

```
MIT License

Copyright (c) 2026 Dark Reader Ltd.

All rights reserved.

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
```


## CodeMirror 6

The DevTools source editor includes CodeMirror 6 packages, copyright Marijn Haverbeke and contributors, distributed under the MIT license. https://codemirror.net/


## axe-core

Developer Tools accessibility audits bundle axe-core, copyright Deque Systems, Inc., licensed under MPL-2.0. The license is included in Resources/DevTools/axe-LICENSE. https://github.com/dequelabs/axe-core

Heap snapshot graph analysis uses WebKit's `HeapSnapshot.js` worker algorithm
(BSD 3-Clause, Google Inc. and Apple Inc.). The complete copyright notice and
license are retained in `Resources/DevTools/heap-snapshot.js`.
Source: https://github.com/WebKit/WebKit/blob/main/Source/WebInspectorUI/UserInterface/Workers/HeapSnapshot/HeapSnapshot.js


## GeckoView

`Android/engine-gecko/` holds files and a patch from Mozilla's GeckoView,
licensed under the Mozilla Public License 2.0; each file keeps its license
header. https://mozilla.org/MPL/2.0/

## Chromium and the Chromium Embedded Framework

`OpalCore/cef-patches/` holds patches to Chromium and CEF, under their
BSD 3-Clause licenses (Copyright The Chromium Authors; Copyright Marshall A.
Greenblatt). The CEF binary distribution is downloaded at build time by
`scripts/cef/fetch.sh`, not kept in this repository; its own license and the
Chromium third-party notices ship inside it.

## Vane

https://github.com/notnaki/vane. How a row of tabs
and the list of spaces are written and read back (Sources/Opal/BackupsLastGood.swift:
the file before kept as the last good copy, a damaged one kept under its own
name, the write given up when that copy cannot be made) and the files kept as
found after an unclean quit (`Backups.keepAsFound` in Sources/Opal/Backups.swift)
are adapted from Vane's RecoverySnapshots.swift.

```
MIT License

Copyright (c) 2026 Nuh Naci Kusculu

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
```

## Vane and Search: downloads that survive a quit

Sources/Opal/DownloadResume.swift (a record per download, its resume data
kept in a file of its own with a SHA-256, the checks before old resume data
is handed to WebKit and before a file is published, and every download
stopped for its resume data at quit) adapts Vane's Sources/Vane/Downloads.swift
(Record, writeResume, resumeBlocker, validFileSize, pauseAll). The refusal of
an https-to-http redirect in Sources/Opal/WebKitDownloads.swift adapts its
download(_:willPerformHTTPRedirection:newRequest:decisionHandler:).
Tests/OpalTests/DownloadHTTPFixture.swift is Vane's
Tests/VaneTests/DownloadHTTPFixture.swift ported to Swift Testing, and
Tests/OpalTests/DownloadReliabilityTests.swift follows its
DownloadReliabilityTests and DownloadWebKitTests. Copyright (c) 2026 Nuh
Naci Kusculu, under the MIT License printed above for Vane.

The Stalled state (Sources/Opal/Hoard.swift: `Fetch.stalled`,
`checkStalls`) and asking again from the top only for a plain GET or HEAD
(`DownloadResume.replayable`) adapt Search's Sources/Search/Fetching.swift
(FetchEntry.stalled, watchForStall, replayable). Copyright (c) 2026 Office
Commun, under the MIT License printed above for Yab.

## Matcha

https://github.com/MatchaBrowser/Matcha. `Lenient` in
Sources/Opal/BackupsLenient.swift, which reads a list entry by
entry and drops only the ones that cannot be read, is MatchaCore's
Lenient.swift, changed only in being internal to this module. Licensed under
the Apache License, Version 2.0 (the same license as LICENSE in this
repository). Matcha's NOTICE:

```
Matcha
Copyright 2026 Jérémy Mouton

This product is licensed under the Apache License, Version 2.0 (see LICENSE).
```

## The earlier Opal and Search (dated backups)

The dated copies of the sidebar (Sources/Opal/Backups.swift) take the shape
of a copy from the earlier Opal's Backups.swift and the days kept from Search's `Backups`
(Store.swift), both MIT, Copyright (c) 2026 Office Commun, under the license
text given above for the original source.
