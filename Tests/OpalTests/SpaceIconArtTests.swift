import AppKit
import Testing
import SyncKit
@testable import Opal

@MainActor
struct SpaceIconArtTests {
    @Test func everySavedSpaceSymbolHasADrawingAtSidebarSize() throws {
        let symbols = SpaceSymbols.all.map(\.symbol)
        #expect(symbols.count == 112)
        #expect(SpaceDraft.symbolsOffered == symbols)
        #expect(Set(SpaceIconArt.catalog.keys) == Set(symbols))
        for symbol in symbols {
            let image = try #require(SpaceIconArt.art(symbol), "\(symbol)")
            #expect(image.isTemplate)
            #expect(image.size == NSSize(width: 24, height: 24))
            let small = NSImage(size: NSSize(width: 14, height: 14))
            small.lockFocus()
            image.draw(in: NSRect(x: 0, y: 0, width: 14, height: 14))
            small.unlockFocus()
            let data = try #require(small.tiffRepresentation)
            let pixels = try #require(NSBitmapImageRep(data: data))
            let visible = (0..<pixels.pixelsHigh).contains { y in
                (0..<pixels.pixelsWide).contains { x in
                    (pixels.colorAt(x: x, y: y)?.alphaComponent ?? 0) > 0.1
                }
            }
            #expect(visible, "\(symbol) must draw ink at 14 points")
        }
    }

    @Test func selectedCentralVariantsAndUnselectedArcGlyphsStayDistinct() {
        #expect(SpaceIconArt.catalog.values.filter { $0.source.hasPrefix("central:") }.count == 31)
        #expect(SpaceIconArt.catalog.values.filter { $0.source.hasPrefix("ionicons:") }.count == 25)
        // These were deliberate choices, not the first proposed variants.
        #expect(SpaceIconArt.catalog["heart.fill"]?.source == "central:IconHeart2")
        #expect(SpaceIconArt.catalog["asterisk"]?.source == "central:IconFormFlower")
        #expect(SpaceIconArt.catalog["theatermasks.fill"]?.source == "central:IconGhost")
        #expect(SpaceIconArt.catalog["flag.fill"]?.source == "ionicons:flag")
        #expect(SpaceIconArt.catalog["music.note"]?.source == "ionicons:musical-notes")
        #expect(SpaceIconArt.catalog["cup.and.saucer.fill"]?.source == "ionicons:pizza")
    }

    @Test func menuSizingDoesNotResizeTheCachedSidebarDrawing() throws {
        let cached = try #require(SpaceIconArt.art("star.fill"))
        let menu = Spaces.picture(emoji: "star.fill", side: 20)
        #expect(menu.isTemplate)
        #expect(menu.size == NSSize(width: 14, height: 14))
        #expect(cached.size == NSSize(width: 24, height: 24))
        #expect(SpaceIconArt.art("not-a-space-symbol") == nil)
    }

    @Test func searchFindsTheDrawnIconAndKeepsTheOldSymbolKey() {
        #expect(SpaceDraft.symbols(matching: "saturn") == ["globe.americas.fill"])
        #expect(SpaceDraft.symbols(matching: "pizza") == ["cup.and.saucer.fill"])
        #expect(SpaceDraft.symbols(matching: "ghost") == ["theatermasks.fill"])
        let music = SpaceDraft.symbols(matching: "music")
        #expect(music.first == "music.note")
        for symbol in ["headphones", "mic.fill", "guitars.fill", "pianokeys"] {
            #expect(music.contains(symbol))
        }
    }

    @Test func trayCatalogMatchesFolderArtWithoutRewritingLegacyIcons() throws {
        let draft = SpaceDraft(prefs: Preferences(), tab: nil)
        for legacy in ["star.fill", "cup.and.saucer.fill", "paperplane.fill", "🧪"] {
            draft.pick(icon: legacy)
            let picker = TrayStep(draft: draft, step: .emoji, width: 304, wheel: 220).iconPicker
            #expect(picker.mark == legacy)
            #expect(picker.space != nil)
            #expect(draft.icon == legacy)
            #expect(Spaces.picture(emoji: legacy, side: 20).size.width > 0)
        }
        let symbols = IconPicker.spaceIcons(matching: "", forFolder: false)
        let folders = IconPicker.spaceIcons(matching: "", forFolder: true)
        #expect(symbols == SpaceDraft.symbolsOffered)
        for (symbol, folder) in zip(symbols, folders) {
            #expect(CustomMarks.image(folder) === SpaceIconArt.art(symbol))
        }
        #expect(SpaceIconArt.art("paperplane.fill") == nil)
        #expect(NSImage(systemSymbolName: "paperplane.fill", accessibilityDescription: nil) != nil)
    }

    @Test func keptTabCatalogDrawsTheApprovedArtAndKeepsExistingMarks() throws {
        for legacy in ["icon:rocket", "space:star.fill", "🧪"] {
            var chosen = legacy
            let picker = IconPicker(mark: chosen, pick: { chosen = $0 ?? "" }, close: {})
            #expect(picker.mark == legacy)
            #expect(chosen == legacy)
            #expect(CustomMarks.image(legacy) != nil)
            for mark in picker.icons(matching: "") {
                let art = try #require(CustomMarks.image(mark))
                #expect(art === SpaceIconArt.art(String(mark.dropFirst(6))))
            }
            picker.pick("space:cup.and.saucer.fill")
            #expect(chosen == "space:cup.and.saucer.fill")
        }
    }


    @Test func groupsPartitionTheCatalogInItsSavedOrder() {
        let symbols = SpaceSymbols.all.map(\.symbol)
        #expect(SpaceSymbols.groups.map(\.title) == ["Essentials", "Work", "Shopping", "Travel", "Home", "Creative", "Learning", "Life & hobbies"])
        #expect(SpaceSymbols.groups.map { $0.symbols.count } == [56, 8, 8, 8, 8, 8, 8, 8])
        #expect(SpaceSymbols.groups.flatMap(\.symbols) == symbols)
        #expect(Set(symbols).count == symbols.count)
        for group in SpaceSymbols.groups.dropFirst() {
            for symbol in group.symbols {
                #expect(SpaceIconArt.catalog[symbol]?.source == "sf:" + symbol)
                #expect(SpaceIconArt.catalog[symbol]?.svg == "")
                #expect(SpaceDraft.symbols(matching: group.title).contains(symbol))
            }
        }
    }

    @Test func originalSymbolOrderAndEmojiTwinsRemainCompatible() {
        let original: [(String, String)] = [
            ("star.fill", "⭐️"),
            ("bookmark.fill", "🔖"),
            ("heart.fill", "❤️"),
            ("flag.fill", "🚩"),
            ("bolt.fill", "⚡️"),
            ("triangle.fill", "🔺"),
            ("asterisk", "✳️"),
            ("bell.fill", "🔔"),
            ("lightbulb.fill", "💡"),
            ("square.on.circle.fill", "🔷"),
            ("square.grid.2x2.fill", "🔲"),
            ("circle.grid.3x3.fill", "🎲"),
            ("square.3.layers.3d", "🥞"),
            ("cylinder.fill", "🗄️"),
            ("rectangle.stack.fill", "🗂️"),
            ("square.fill.on.square.fill", "📑"),
            ("folder.fill", "📁"),
            ("tray.fill", "📥"),
            ("calendar", "📅"),
            ("envelope.fill", "✉️"),
            ("checkmark.square.fill", "✅"),
            ("doc.fill", "📄"),
            ("book.fill", "📖"),
            ("ellipsis.bubble.fill", "💬"),
            ("person.2.fill", "👥"),
            ("apple.terminal.fill", "💻"),
            ("wrench.and.screwdriver.fill", "🛠️"),
            ("square.fill", "⬛️"),
            ("oval.portrait.fill", "🥚"),
            ("circle.fill", "⚫️"),
            ("moon.fill", "🌙"),
            ("sun.max.fill", "☀️"),
            ("globe.americas.fill", "🌎"),
            ("leaf.fill", "🍃"),
            ("cloud.fill", "☁️"),
            ("pawprint.fill", "🐾"),
            ("basket.fill", "🧺"),
            ("gift.fill", "🎁"),
            ("bed.double.fill", "🛏️"),
            ("fork.knife", "🍴"),
            ("dumbbell.fill", "🏋️"),
            ("airplane", "✈️"),
            ("music.note", "🎵"),
            ("paintpalette.fill", "🎨"),
            ("video.fill", "🎥"),
            ("bandage.fill", "🩹"),
            ("chevron.left.forwardslash.chevron.right", "⌨️"),
            ("baseball.fill", "⚾️"),
            ("cloud", "🌥️"),
            ("map.fill", "🗺️"),
            ("flame.fill", "🔥"),
            ("cup.and.saucer.fill", "☕️"),
            ("theatermasks.fill", "🎭"),
            ("scroll.fill", "📜"),
            ("hand.thumbsup.fill", "👍"),
            ("tram.fill", "🚆"),
        ]
        #expect(Array(SpaceSymbols.all.prefix(56)).map(\.symbol) == original.map { $0.0 })
        for (symbol, emoji) in original {
            #expect(SpaceSymbols.emoji(symbol) == emoji)
            #expect(SpaceSymbols.wire(shown: emoji, synced: symbol) == symbol)
            #expect(SpaceSymbols.kept(incoming: emoji, had: symbol) == symbol)
        }
        for (symbol, emoji) in SpaceSymbols.all.dropFirst(56) {
            #expect(!SpaceSymbols.isSymbol(emoji))
            #expect(SpaceSymbols.wire(shown: emoji, synced: symbol) == symbol)
            #expect(SpaceSymbols.kept(incoming: emoji, had: symbol) == symbol)
            #expect(SpaceSymbols.kept(incoming: emoji, had: symbol, choice: emoji) == emoji)
        }
        #expect(SpaceSymbols.emoji("future.symbol") == "📁")
        #expect(SpaceSymbols.wire(shown: "📁", synced: "future.symbol") == "future.symbol")
    }

    @Test func unavailableNativeSymbolsHaveAVisibleFallback() throws {
        let image = try #require(SpaceIconArt.nativeSymbol("opal.missing.symbol"))
        #expect(image.size.width > 0)
        #expect(image.size.height > 0)
        let data = try #require(image.tiffRepresentation)
        let pixels = try #require(NSBitmapImageRep(data: data))
        #expect((0..<pixels.pixelsHigh).contains { y in
            (0..<pixels.pixelsWide).contains { x in
                (pixels.colorAt(x: x, y: y)?.alphaComponent ?? 0) > 0.1
            }
        })
    }

}
