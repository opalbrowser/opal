import AppKit
import OpalStore
import SwiftUI
import UniformTypeIdentifiers

/// The app icon a person picked in Appearance › App Icon: a stone on a
/// background, or a picture of their own. The pick goes with Sync; the
/// picture, and whether it is worn, stay on this Mac.
///
/// The pick has a key of its own and not upstream's (AppIconStyle.key): a
/// Mac on an older Opal puts an icon it doesn't know back to the default
/// there, and Sync would carry that to the others.
@MainActor
enum StoneIcons {
    typealias Pick = StoneDraw.Pick

    static func pick(_ saved: String?) -> Pick { saved.flatMap(Pick.init(id:)) ?? .standard }
    static var pick: Pick { pick(Store.settings.string(forKey: StoneDraw.pickKey)) }

    static var ownFile: URL { Store.folder.appendingPathComponent("AppIcon.png") }
    static var hasOwn: Bool { FileManager.default.fileExists(atPath: ownFile.path) }
    static var wearsOwn: Bool { Store.settings.bool(forKey: StoneDraw.ownKey) && hasOwn }

    /// Icon/Stones: in the app's Resources, or the source's for a SwiftPM run.
    static var stones: URL? {
        if Bundle.main.bundleIdentifier != nil { return Bundle.main.resourceURL?.appendingPathComponent("Stones") }
        return SourceTree.file("Icon/Stones")
    }

    static func wear(_ pick: Pick) {
        Store.settings.set(pick.id, forKey: StoneDraw.pickKey)
        Store.settings.removeObject(forKey: StoneDraw.ownKey)
        changed()
    }

    static func wearOwn() {
        guard hasOwn else { return }
        Store.settings.set(ownFile.path, forKey: StoneDraw.ownPathKey)
        Store.settings.set(true, forKey: StoneDraw.ownKey)
        changed()
    }

    enum Refused: Error { case notAPicture }

    /// Any picture made into an icon, kept in Opal's folder and worn. The
    /// file it came from is only read, and no larger than an icon needs.
    static func take(_ data: Data) throws {
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                                        kCGImageSourceThumbnailMaxPixelSize: 1024]
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let picture = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary),
              let icon = StoneDraw.own(picture)?.cgImage(forProposedRect: nil, context: nil, hints: nil),
              let png = NSBitmapImageRep(cgImage: icon).representation(using: .png, properties: [:]) else { throw Refused.notAPicture }
        try FileManager.default.createDirectory(at: Store.folder, withIntermediateDirectories: true)
        try png.write(to: ownFile, options: .atomic)
        keptOwn = nil
        wearOwn()
    }

    static func removeOwn() {
        try? FileManager.default.removeItem(at: ownFile)
        keptOwn = nil
        Store.settings.removeObject(forKey: StoneDraw.ownKey)
        Store.settings.removeObject(forKey: StoneDraw.ownPathKey)
        changed()
    }

    private static func changed() {
        AppIconStyle.applySaved()
        AppIconStyle.announce()
    }

    private static var keptOwn: NSImage?
    static var own: NSImage? {
        if keptOwn == nil { keptOwn = (try? Data(contentsOf: ownFile)).flatMap(NSImage.init(data:)) }
        return keptOwn
    }

    /// What the Dock is given, or nil for the app's own icon.
    static func dockImage(dark: Bool) -> NSImage? {
        if wearsOwn, let own { return own }
        guard pick != .standard, let stones else { return nil }
        return StoneDraw.image(pick, dark: dark, stones: stones)
    }

    /// The icon as the Dock shows it, for Settings.
    static func picture(dark: Bool) -> NSImage { dockImage(dark: dark) ?? AppIconStyle.picture(.original, dark: dark) }

    static var title: String { wearsOwn ? "Your own picture" : pick == .standard ? "Default" : pick.stone.name }

    private static var keptArt: [String: NSImage] = [:]
    static func art(_ stone: StoneDraw.Stone, on plate: StoneDraw.Plate) -> NSImage {
        let key = stone == .mono && plate.light ? "mono-ink" : stone.rawValue
        if let image = keptArt[key] { return image }
        guard let stones, let art = StoneDraw.art(stone, on: plate, stones: stones) else { return NSImage() }
        let image = NSImage(cgImage: art, size: NSSize(width: art.width, height: art.height))
        keptArt[key] = image
        return image
    }
}

/// The Dock's icon in Appearance: the chosen one small beside its name, the
/// whole row opening App Icon.
struct AppIconRow: View {
    @ObservedObject var model: SettingsModel
    @AppStorage(StoneDraw.pickKey, store: Store.settings) private var pick = ""
    @AppStorage(StoneDraw.ownKey, store: Store.settings) private var own = false
    @State private var dark = AppIconStyle.systemDark

    var body: some View {
        Button { model.go(.appIcon) } label: {
            SettingsRow("App icon") {
                HStack(spacing: 6) {
                    Image(nsImage: StoneIcons.picture(dark: dark))
                        .resizable()
                        .interpolation(.high)
                        .frame(width: 24, height: 24)
                    Text(StoneIcons.title)
                        .foregroundStyle(.secondary)
                    SettingsChevron()
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHint("Opens App Icon")
        .onReceive(AppIconStyle.systemChangedLate) { _ in dark = AppIconStyle.systemDark }
    }
}

/// A stone on its background as an icon, at any size, without the room the
/// Dock's picture leaves for a shadow.
private struct StoneTile: View {
    let stone: StoneDraw.Stone
    let plate: StoneDraw.Plate
    let side: CGFloat
    var dark = false
    /// Auto shown as both of its halves, not as the one worn now.
    var split = false

    var body: some View {
        ZStack {
            face(plate.shown(dark: split ? false : dark))
            if split, plate == .auto {
                face(.night).mask(alignment: .trailing) { Rectangle().frame(width: side / 2) }
            }
        }
        .frame(width: side, height: side)
        .clipShape(shape)
        .overlay { shape.strokeBorder(Color.gray.opacity(0.35), lineWidth: 1) }
        .accessibilityHidden(true)
    }

    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: side * StoneDraw.corner, style: .continuous) }

    private func face(_ plate: StoneDraw.Plate) -> some View {
        ZStack {
            Color(cgColor: plate.color)
            Image(nsImage: StoneIcons.art(stone, on: plate))
                .resizable()
                .interpolation(.high)
                .padding(side * StoneDraw.stoneInset)
        }
    }
}

/// Appearance › App Icon: the icon worn now, large; the stones and the
/// backgrounds it is made of, each worn at a click; and a picture of your own.
struct AppIconPage: View {
    @AppStorage(StoneDraw.pickKey, store: Store.settings) private var saved = ""
    @AppStorage(StoneDraw.ownKey, store: Store.settings) private var owned = false
    @State private var dark = AppIconStyle.systemDark
    @State private var hasOwn = StoneIcons.hasOwn
    @State private var refused = false
    @State private var dropping = false

    private var pick: StoneDraw.Pick { StoneIcons.pick(saved) }
    private var wearsOwn: Bool { owned && hasOwn }

    private var note: String {
        if wearsOwn { return "Only on this Mac" }
        return pick.plate == .auto ? "Snow while your Mac is light, Night while it is dark" : "On \(pick.plate.name)"
    }

    var body: some View {
        Section {} header: { head }
            .onReceive(AppIconStyle.systemChangedLate) { _ in dark = AppIconStyle.systemDark }
        Section {
            group("Stone") {
                HStack(alignment: .top, spacing: 4) {
                    ForEach(StoneDraw.Stone.allCases) { stone in
                        choice(stone.name, side: 76, gap: 4, ring: 22, font: 12, on: !wearsOwn && pick.stone == stone) {
                            StoneIcons.wear(.init(stone: stone, plate: pick.plate))
                        } tile: {
                            StoneTile(stone: stone, plate: pick.plate, side: 76, dark: dark)
                        }
                    }
                }
            }
            group("Background") {
                HStack(alignment: .top, spacing: 2) {
                    ForEach(StoneDraw.Plate.allCases) { plate in
                        choice(plate.name, side: 42, gap: 3, ring: 13, font: 11, on: !wearsOwn && pick.plate == plate) {
                            StoneIcons.wear(.init(stone: pick.stone, plate: plate))
                        } tile: {
                            StoneTile(stone: pick.stone, plate: plate, side: 42, split: true)
                        }
                    }
                }
            }
        }
        Section {
            ownRow
        } footer: {
            SettingsNote("The Dock keeps your icon after you quit Opal. Finder shows the original.")
        }
    }

    private var head: some View {
        VStack(spacing: 0) {
            // The whole picture is drawn larger than its plate, whose size this is.
            Image(nsImage: StoneIcons.picture(dark: dark))
                .resizable()
                .interpolation(.high)
                .frame(width: 148 / StoneDraw.body, height: 148 / StoneDraw.body)
                .frame(width: 148, height: 148)
                .accessibilityHidden(true)
            Text(wearsOwn ? "Your own picture" : pick.stone.name)
                .font(.system(size: 22, weight: .bold))
                .foregroundStyle(.primary)
                .padding(.top, 16)
            Text(note)
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
                .padding(.top, 4)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
        .textCase(nil)
        .accessibilityElement(children: .combine)
    }

    private func group<Tiles: View>(_ title: String, @ViewBuilder tiles: () -> Tiles) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title)
                .fontWeight(.semibold)
                .accessibilityAddTraits(.isHeader)
            tiles()
        }
        .padding(.vertical, 6)
    }

    private func choice<Tile: View>(_ name: String, side: CGFloat, gap: CGFloat, ring: CGFloat, font: CGFloat, on: Bool,
                                    wear: @escaping () -> Void, @ViewBuilder tile: () -> Tile) -> some View {
        Button(action: wear) {
            VStack(spacing: 6) {
                tile()
                    .padding(gap)
                    .overlay {
                        RoundedRectangle(cornerRadius: ring, style: .continuous)
                            .strokeBorder(Color.accentColor, lineWidth: 2.5)
                            .opacity(on ? 1 : 0)
                    }
                Text(name)
                    .font(.system(size: font, weight: on ? .semibold : .regular))
                    .lineLimit(1)
                    .fixedSize()
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(name)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private var ownRow: some View {
        HStack(spacing: 12) {
            if hasOwn, let own = StoneIcons.own {
                Button { StoneIcons.wearOwn() } label: {
                    Image(nsImage: own)
                        .resizable()
                        .interpolation(.high)
                        .frame(width: 48 / StoneDraw.body, height: 48 / StoneDraw.body)
                        .frame(width: 48, height: 48)
                        .padding(4)
                        .overlay {
                            RoundedRectangle(cornerRadius: 48 * StoneDraw.corner + 4, style: .continuous) // design: around the icon's own corner
                                .strokeBorder(Color.accentColor, lineWidth: 2.5)
                                .opacity(wearsOwn ? 1 : 0)
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Use your own picture")
                .accessibilityAddTraits(wearsOwn ? .isSelected : [])
            } else {
                RoundedRectangle(cornerRadius: 48 * StoneDraw.corner, style: .continuous) // design: the icon's own corner
                    .strokeBorder(dropping ? Color.accentColor : Color.secondary, style: StrokeStyle(lineWidth: 1.5, dash: [4, 4]))
                    .overlay { Image(systemName: "plus").font(.system(size: 15, weight: .medium)) }
                    .frame(width: 48, height: 48)
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 3) { // design: SettingsRow's own gap
                Text("Your own picture")
                Text(refused ? "That file isn't a picture Opal can read." : "Choose one or drop it here. It stays on this Mac.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if hasOwn {
                Button("Remove") {
                    StoneIcons.removeOwn()
                    hasOwn = false
                }
            }
            Button("Choose Image…") { choose() }
        }
        .contentShape(Rectangle())
        .onDrop(of: [.fileURL, .image], isTargeted: $dropping) { drop($0) }
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = false
        panel.prompt = "Use Image"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        take(try? Data(contentsOf: url))
    }

    private func drop(_ providers: [NSItemProvider]) -> Bool {
        guard let provider = providers.first else { return false }
        if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
            _ = provider.loadObject(ofClass: URL.self) { url, _ in
                let data = url.flatMap { try? Data(contentsOf: $0) }
                Task { @MainActor in take(data) }
            }
        } else {
            _ = provider.loadDataRepresentation(forTypeIdentifier: UTType.image.identifier) { data, _ in
                Task { @MainActor in take(data) }
            }
        }
        return true
    }

    private func take(_ data: Data?) {
        do {
            guard let data else { throw StoneIcons.Refused.notAPicture }
            try StoneIcons.take(data)
            refused = false
            hasOwn = true
        } catch { refused = true }
    }
}
