import SwiftUI

// A picture of what a setting does, at the head of its row: the window in
// small, with the part the setting changes drawn in the row's color. The
// twenty of them are drawn from marks, not kept as images, so they stay
// sharp at any scale and weigh nothing.

/// The settings that wear a picture, by their row's id (SettingsIndex).
enum SettingsPicture: String, CaseIterable {
    case theme, glass, density
    case sidebarButton = "sidebar-button"
    case fullURL = "full-url"
    case bookmarksBar = "bookmarks-bar"
    case tidy
    case peekClick = "peek-click"
    case floatLeave = "float-leave"
    case smallLinks = "small-links"
    case darkPages = "dark-pages"
    case readingMode = "reading-mode"
    case instantLinks = "ai-instant-links"
    case linkPreviews = "ai-link-previews"
    case tidyTabs = "tidy-tabs"
    case agentsRow = "agents-row"
    case shield, consent
    case liveFolders = "live-folders"
    case boosts

    static let size = CGSize(width: 88, height: 56)

    /// The list a page's row on its tab stands for, where it has a picture.
    init?(list page: SettingsPage) {
        switch page {
        case .liveFolders: self = .liveFolders
        case .boosts: self = .boosts
        default: return nil
        }
    }

    /// One shape of a picture, in the picture's own 88 by 56.
    struct Mark {
        enum Shape {
            case rect(CGRect, CGFloat)
            case circle(CGPoint, CGFloat)
            case lines([[CGPoint]], closed: Bool)
        }

        var shape: Shape
        var fill: UInt32?
        var alpha: Double = 1
        var stroke: UInt32?
        var width: CGFloat = 1
        var dash: [CGFloat] = []

        static func rect(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, r: CGFloat, fill: UInt32? = nil, alpha: Double = 1,
                         stroke: UInt32? = nil, width: CGFloat = 1, dash: [CGFloat] = []) -> Mark {
            Mark(shape: .rect(CGRect(x: x, y: y, width: w, height: h), r), fill: fill, alpha: alpha, stroke: stroke, width: width, dash: dash)
        }

        static func circle(_ x: CGFloat, _ y: CGFloat, _ r: CGFloat, fill: UInt32? = nil, stroke: UInt32? = nil, width: CGFloat = 1) -> Mark {
            Mark(shape: .circle(CGPoint(x: x, y: y), r), fill: fill, stroke: stroke, width: width)
        }

        static func lines(_ runs: [[CGPoint]], closed: Bool = false, fill: UInt32? = nil, stroke: UInt32? = nil, width: CGFloat = 1) -> Mark {
            Mark(shape: .lines(runs, closed: closed), fill: fill, stroke: stroke, width: width)
        }

        var path: Path {
            switch shape {
            case .rect(let rect, let corner):
                return Path(roundedRect: rect, cornerRadius: corner, style: .continuous)
            case .circle(let center, let radius):
                return Path(ellipseIn: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2))
            case .lines(let runs, let closed):
                var path = Path()
                for run in runs {
                    path.addLines(run)
                    if closed { path.closeSubpath() }
                }
                return path
            }
        }
    }

    // design: the pictures' own colors, as the design drew them: a pastel ground and its two inks a picture
    var marks: [Mark] {
        func P(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: y) }
        return switch self {
        case .theme: [
            .rect(0, 0, 88, 56, r: 0, fill: 0xDBD6F7),
            .rect(10, 7, 68, 42, r: 3, fill: 0xFFFFFF),
            .rect(44, 7, 34, 42, r: 3, fill: 0x2B2A33),
            .rect(44, 7, 6, 42, r: 0, fill: 0x2B2A33),
            .circle(13.5, 10.5, 1.1, fill: 0xFF5F57),
            .circle(16.8, 10.5, 1.1, fill: 0xFEBC2E),
            .circle(20.1, 10.5, 1.1, fill: 0x28C840),
            .rect(15, 17, 22, 2.5, r: 1.2, fill: 0xD9D7E8),
            .rect(15, 23, 15, 2.5, r: 1.2, fill: 0xD9D7E8),
            .rect(15, 29, 19, 2.5, r: 1.2, fill: 0xADA3EB),
            .rect(50, 17, 22, 2.5, r: 1.2, fill: 0x56546B),
            .rect(50, 23, 15, 2.5, r: 1.2, fill: 0x56546B),
            .rect(50, 29, 19, 2.5, r: 1.2, fill: 0x6654D1),
        ]
        case .glass: [
            .rect(0, 0, 88, 56, r: 0, fill: 0xCFE3FA),
            .circle(20, 16, 15, fill: 0x80ADF0),
            .circle(24, 46, 12, fill: 0xF2A880),
            .rect(34, 7, 44, 42, r: 3, fill: 0xFFFFFF),
            .rect(10, 7, 26, 42, r: 3, fill: 0xFFFFFF, alpha: 0.5),
            .rect(14, 17, 17, 3, r: 1.5, fill: 0x2666D6),
            .rect(14, 23, 14, 3, r: 1.5, fill: 0xFFFFFF),
            .rect(14, 29, 16, 3, r: 1.5, fill: 0xFFFFFF),
            .rect(40, 15, 30, 2.5, r: 1.2, fill: 0xDDE6F3),
            .rect(40, 21, 22, 2.5, r: 1.2, fill: 0xDDE6F3),
        ]
        case .density: [
            .rect(0, 0, 88, 56, r: 0, fill: 0xCFEDDE),
            .rect(10, 7, 68, 42, r: 3, fill: 0xFFFFFF),
            .rect(10, 7, 26, 42, r: 3, fill: 0xEAF6F0),
            .rect(14, 14, 18, 3, r: 1.5, fill: 0x1F855C),
            .rect(14, 19, 15, 3, r: 1.5, fill: 0x7AC4A1),
            .rect(14, 24, 17, 3, r: 1.5, fill: 0x7AC4A1),
            .rect(14, 29, 13, 3, r: 1.5, fill: 0x7AC4A1),
            .rect(14, 34, 16, 3, r: 1.5, fill: 0x7AC4A1),
            .rect(14, 39, 12, 3, r: 1.5, fill: 0x7AC4A1),
            .rect(42, 15, 28, 2.5, r: 1.2, fill: 0xE3E8E5),
            .rect(42, 21, 20, 2.5, r: 1.2, fill: 0xE3E8E5),
        ]
        case .sidebarButton: [
            .rect(0, 0, 88, 56, r: 0, fill: 0xFCF0C2),
            .rect(10, 7, 68, 42, r: 3, fill: 0xFFFFFF),
            .circle(13.5, 10.5, 1.1, fill: 0xFF5F57),
            .circle(16.8, 10.5, 1.1, fill: 0xFEBC2E),
            .circle(20.1, 10.5, 1.1, fill: 0x28C840),
            .rect(13, 15, 11, 8, r: 2, fill: 0xF0CC5C),
            .rect(15, 17, 7, 4, r: 0.8, stroke: 0x7A5600, width: 0.9),
            .lines([[P(17.5, 17), P(17.5, 21)]], stroke: 0x7A5600, width: 0.9),
            .rect(16, 29, 50, 2.5, r: 1.2, fill: 0xEDE7D2),
            .rect(16, 35, 38, 2.5, r: 1.2, fill: 0xEDE7D2),
            .rect(16, 41, 44, 2.5, r: 1.2, fill: 0xEDE7D2),
        ]
        case .fullURL: [
            .rect(0, 0, 88, 56, r: 0, fill: 0xCFE3FA),
            .rect(10, 7, 68, 42, r: 3, fill: 0xFFFFFF),
            .rect(14, 13, 60, 10, r: 5, fill: 0xEEF3FB),
            .rect(18, 16.5, 3, 3, r: 0.6, fill: 0x2666D6),
            .rect(24, 17, 45, 2, r: 1, fill: 0x2666D6),
            .rect(16, 30, 48, 2.5, r: 1.2, fill: 0xDDE6F3),
            .rect(16, 36, 36, 2.5, r: 1.2, fill: 0xDDE6F3),
        ]
        case .bookmarksBar: [
            .rect(0, 0, 88, 56, r: 0, fill: 0xFCE0CC),
            .rect(10, 7, 68, 42, r: 3, fill: 0xFFFFFF),
            .circle(13.5, 10.5, 1.1, fill: 0xFF5F57),
            .circle(16.8, 10.5, 1.1, fill: 0xFEBC2E),
            .circle(20.1, 10.5, 1.1, fill: 0x28C840),
            .rect(14, 16, 13, 5, r: 2.5, fill: 0xD6612A),
            .rect(29, 16, 13, 5, r: 2.5, fill: 0xF2A880),
            .rect(44, 16, 13, 5, r: 2.5, fill: 0xF2A880),
            .rect(59, 16, 13, 5, r: 2.5, fill: 0xF2A880),
            .rect(14, 27, 50, 2.5, r: 1.2, fill: 0xF1E4DA),
            .rect(14, 33, 40, 2.5, r: 1.2, fill: 0xF1E4DA),
            .rect(14, 39, 46, 2.5, r: 1.2, fill: 0xF1E4DA),
        ]
        case .tidy: [
            .rect(0, 0, 88, 56, r: 0, fill: 0xE0E3EB),
            .rect(10, 7, 40, 42, r: 3, fill: 0xFFFFFF),
            .rect(15, 14, 28, 4, r: 2, fill: 0x474F63),
            .rect(15, 21, 24, 4, r: 2, fill: 0x9EA6B5),
            .rect(15, 28, 26, 4, r: 2, fill: 0x9EA6B5, alpha: 0.35),
            .rect(15, 35, 20, 4, r: 2, fill: 0x9EA6B5, alpha: 0.35),
            .circle(64, 28, 11, fill: 0xFFFFFF, stroke: 0x474F63, width: 1.6),
            .lines([[P(64, 21.5), P(64, 28), P(68, 30.5)]], stroke: 0x474F63, width: 1.6),
        ]
        case .peekClick: [
            .rect(0, 0, 88, 56, r: 0, fill: 0xDBD6F7),
            .rect(10, 7, 68, 42, r: 3, fill: 0xFFFFFF),
            .rect(16, 14, 40, 2.5, r: 1.2, fill: 0xE3E1EE),
            .rect(16, 20, 30, 2.5, r: 1.2, fill: 0xE3E1EE),
            .rect(10, 7, 68, 42, r: 3, fill: 0x2B2A33, alpha: 0.18),
            .rect(24, 13, 40, 32, r: 3, fill: 0xFFFFFF, stroke: 0x6654D1, width: 1.2),
            .rect(29, 19, 26, 2.5, r: 1.2, fill: 0x6654D1),
            .rect(29, 25, 30, 2.5, r: 1.2, fill: 0xE3E1EE),
            .rect(29, 31, 22, 2.5, r: 1.2, fill: 0xE3E1EE),
        ]
        case .floatLeave: [
            .rect(0, 0, 88, 56, r: 0, fill: 0xFAD9E3),
            .rect(10, 7, 68, 42, r: 3, fill: 0xFFFFFF),
            .rect(16, 14, 44, 2.5, r: 1.2, fill: 0xF0E1E6),
            .rect(16, 20, 34, 2.5, r: 1.2, fill: 0xF0E1E6),
            .rect(16, 26, 40, 2.5, r: 1.2, fill: 0xF0E1E6),
            .rect(50, 32, 24, 14, r: 2, fill: 0x2B2A33),
            .lines([[P(60, 36.5), P(60, 41.5), P(64, 39)]], closed: true, fill: 0xEB91AB),
        ]
        case .darkPages: [
            .rect(0, 0, 88, 56, r: 0, fill: 0xE3D4E6),
            .rect(10, 7, 68, 42, r: 3, fill: 0x23222A),
            .rect(10, 7, 68, 8, r: 3, fill: 0xFFFFFF),
            .rect(10, 12, 68, 3, r: 0, fill: 0xFFFFFF),
            .circle(13.5, 10.5, 1.1, fill: 0xFF5F57),
            .circle(16.8, 10.5, 1.1, fill: 0xFEBC2E),
            .circle(20.1, 10.5, 1.1, fill: 0x28C840),
            .rect(16, 21, 30, 3, r: 1.5, fill: 0xA887AD),
            .rect(16, 28, 50, 2.5, r: 1.2, fill: 0x55525F),
            .rect(16, 34, 44, 2.5, r: 1.2, fill: 0x55525F),
            .rect(16, 40, 48, 2.5, r: 1.2, fill: 0x55525F),
        ]
        case .readingMode: [
            .rect(0, 0, 88, 56, r: 0, fill: 0xCFEDDE),
            .rect(10, 7, 68, 42, r: 3, fill: 0xFBFAF6),
            .rect(28, 13, 26, 3.5, r: 1.7, fill: 0x1F855C),
            .rect(28, 21, 32, 2, r: 1, fill: 0xB9C9C0),
            .rect(28, 25.5, 30, 2, r: 1, fill: 0xB9C9C0),
            .rect(28, 30, 32, 2, r: 1, fill: 0xB9C9C0),
            .rect(28, 34.5, 24, 2, r: 1, fill: 0xB9C9C0),
            .rect(28, 39, 31, 2, r: 1, fill: 0xB9C9C0),
        ]
        case .instantLinks: [
            .rect(0, 0, 88, 56, r: 0, fill: 0xCFE3FA),
            .rect(12, 8, 64, 12, r: 6, fill: 0xFFFFFF, stroke: 0x80ADF0, width: 1),
            .rect(18, 13, 30, 2.5, r: 1.2, fill: 0x2666D6),
            .lines([[P(44, 23), P(44, 30)], [P(41, 27), P(44, 30), P(47, 27)]], stroke: 0x2666D6, width: 1.5),
            .rect(24, 33, 40, 17, r: 2.5, fill: 0xFFFFFF),
            .rect(29, 38, 22, 2.5, r: 1.2, fill: 0x80ADF0),
            .rect(29, 43, 28, 2, r: 1, fill: 0xDDE6F3),
        ]
        case .linkPreviews: [
            .rect(0, 0, 88, 56, r: 0, fill: 0xFCE0CC),
            .rect(10, 7, 68, 42, r: 3, fill: 0xFFFFFF),
            .rect(16, 33, 20, 2.5, r: 1.2, fill: 0xF1E4DA),
            .rect(38, 33, 18, 2.5, r: 1.2, fill: 0xD6612A),
            .rect(16, 39, 44, 2.5, r: 1.2, fill: 0xF1E4DA),
            .rect(30, 11, 40, 18, r: 2.5, fill: 0xFFFFFF, stroke: 0xF2A880, width: 1.2),
            .rect(35, 15.5, 24, 2.5, r: 1.2, fill: 0xD6612A),
            .rect(35, 21, 30, 2, r: 1, fill: 0xF1E4DA),
        ]
        case .tidyTabs: [
            .rect(0, 0, 88, 56, r: 0, fill: 0xDBD6F7),
            .rect(10, 7, 44, 42, r: 3, fill: 0xFFFFFF),
            .rect(15, 13, 5, 4, r: 1, fill: 0x6654D1),
            .rect(22, 13.5, 22, 3, r: 1.5, fill: 0x6654D1),
            .rect(22, 20, 24, 3, r: 1.5, fill: 0xADA3EB),
            .rect(22, 26, 18, 3, r: 1.5, fill: 0xADA3EB),
            .rect(15, 34, 5, 4, r: 1, fill: 0x6654D1),
            .rect(22, 34.5, 20, 3, r: 1.5, fill: 0x6654D1),
            .rect(22, 41, 22, 3, r: 1.5, fill: 0xADA3EB),
            .lines([[P(68, 17), P(70, 22.5), P(75.5, 24.5), P(70, 26.5), P(68, 32), P(66, 26.5), P(60.5, 24.5), P(66, 22.5)]], closed: true, fill: 0x6654D1),
        ]
        case .shield: [
            .rect(0, 0, 88, 56, r: 0, fill: 0xCFEDDE),
            .rect(10, 7, 68, 42, r: 3, fill: 0xFFFFFF),
            .rect(15, 14, 24, 2.5, r: 1.2, fill: 0xE3E8E5),
            .rect(15, 20, 20, 2.5, r: 1.2, fill: 0xE3E8E5),
            .rect(15, 26, 24, 2.5, r: 1.2, fill: 0xE3E8E5),
            .rect(15, 32, 18, 2.5, r: 1.2, fill: 0xE3E8E5),
            .rect(45, 13, 27, 20, r: 2, fill: 0xEEF0F3, stroke: 0x7AC4A1, width: 1, dash: [2, 1.5]),
            .lines([[P(52, 18), P(65, 28)], [P(65, 18), P(52, 28)]], stroke: 0x1F855C, width: 1.6),
        ]
        case .consent: [
            .rect(0, 0, 88, 56, r: 0, fill: 0xFCF0C2),
            .rect(10, 7, 68, 42, r: 3, fill: 0xFFFFFF),
            .rect(16, 14, 44, 2.5, r: 1.2, fill: 0xEDE7D2),
            .rect(16, 20, 34, 2.5, r: 1.2, fill: 0xEDE7D2),
            .rect(10, 35, 68, 14, r: 3, fill: 0xF0CC5C),
            .rect(10, 35, 68, 4, r: 0, fill: 0xF0CC5C),
            .rect(15, 40.5, 30, 2.5, r: 1.2, fill: 0xFFFFFF),
            .circle(68, 42, 4.5, fill: 0xFFFFFF),
            .lines([[P(66, 42), P(67.5, 43.5), P(70.2, 40.7)]], stroke: 0x7A5600, width: 1.3),
        ]
        case .smallLinks: [
            .rect(0, 0, 88, 56, r: 0, fill: 0xFAD9E3),
            .rect(6, 5, 56, 36, r: 3, fill: 0xFFFFFF, alpha: 0.55),
            .rect(40, 20, 40, 30, r: 3, fill: 0xFFFFFF, stroke: 0xEB91AB, width: 1),
            .circle(43.5, 23.5, 1.1, fill: 0xFF5F57),
            .circle(46.8, 23.5, 1.1, fill: 0xFEBC2E),
            .circle(50.1, 23.5, 1.1, fill: 0x28C840),
            .rect(45, 30, 26, 2.5, r: 1.2, fill: 0xCC3866),
            .rect(45, 36, 30, 2.5, r: 1.2, fill: 0xF0E1E6),
            .rect(45, 42, 22, 2.5, r: 1.2, fill: 0xF0E1E6),
        ]
        case .liveFolders: [
            .rect(0, 0, 88, 56, r: 0, fill: 0xFCE0CC),
            .rect(18, 7, 52, 42, r: 3, fill: 0xFFFFFF),
            .rect(23, 13, 6, 5, r: 1, fill: 0xD6612A),
            .rect(32, 14, 22, 3, r: 1.5, fill: 0xD6612A),
            .circle(62, 15.5, 3.5, fill: 0xD6612A),
            .rect(32, 22, 26, 3, r: 1.5, fill: 0xF2A880),
            .rect(32, 29, 20, 3, r: 1.5, fill: 0xF2A880),
            .rect(32, 36, 24, 3, r: 1.5, fill: 0xF2A880),
        ]
        case .boosts: [
            .rect(0, 0, 88, 56, r: 0, fill: 0xE3D4E6),
            .rect(10, 7, 68, 42, r: 3, fill: 0xFFFFFF),
            .rect(10, 7, 68, 13, r: 3, fill: 0xA887AD),
            .rect(10, 16, 68, 4, r: 0, fill: 0xA887AD),
            .rect(16, 26, 40, 2.5, r: 1.2, fill: 0xEADFEC),
            .rect(16, 32, 30, 2.5, r: 1.2, fill: 0xEADFEC),
            .lines([[P(60, 44), P(72, 32)]], stroke: 0x734585, width: 2),
            .lines([[P(70, 25), P(71, 27.5), P(73.5, 28.5), P(71, 29.5), P(70, 32), P(69, 29.5), P(66.5, 28.5), P(69, 27.5)]], closed: true, fill: 0x734585),
        ]
        case .agentsRow: [
            .rect(0, 0, 88, 56, r: 0, fill: 0xE0E3EB),
            .rect(22, 7, 44, 42, r: 3, fill: 0xFFFFFF),
            .rect(27, 13, 28, 3, r: 1.5, fill: 0x9EA6B5),
            .rect(27, 19, 22, 3, r: 1.5, fill: 0x9EA6B5),
            .rect(27, 25, 26, 3, r: 1.5, fill: 0x9EA6B5),
            .rect(22, 36, 44, 13, r: 3, fill: 0xF2F3F6),
            .circle(31, 42.5, 3.2, fill: 0x474F63),
            .circle(40, 42.5, 3.2, fill: 0x9EA6B5),
            .circle(49, 42.5, 3.2, fill: 0x9EA6B5),
        ]
        }
    }
}

/// The picture, 88 by 56: decoration, so VoiceOver passes it by.
struct SettingsPictureView: View {
    let picture: SettingsPicture
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Radius.small, style: .continuous)
        Canvas { context, _ in
            for mark in picture.marks {
                let path = mark.path
                if let fill = mark.fill {
                    context.fill(path, with: .color(Self.color(fill).opacity(mark.alpha)))
                }
                if let stroke = mark.stroke {
                    context.stroke(path, with: .color(Self.color(stroke)),
                                   style: StrokeStyle(lineWidth: mark.width, lineCap: .round, lineJoin: .round, dash: mark.dash))
                }
            }
            // In the dark the pastel sits back, so the row's words still lead.
            if scheme == .dark {
                context.fill(Path(CGRect(origin: .zero, size: SettingsPicture.size)), with: .color(.black.opacity(0.3)))
            }
        }
        .frame(width: SettingsPicture.size.width, height: SettingsPicture.size.height)
        .clipShape(shape)
        .overlay(shape.strokeBorder(Palette.hairline, lineWidth: 1)) // design: a picture's edge, not a card: it holds no rows
        .accessibilityHidden(true)
    }

    private static func color(_ hex: UInt32) -> Color {
        Color(.sRGB, red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255, blue: Double(hex & 0xFF) / 255)
    }
}

extension View {
    /// The row with its setting's picture at its head.
    func settingsPicture(_ picture: SettingsPicture) -> some View {
        HStack(alignment: .center, spacing: 12) {
            SettingsPictureView(picture: picture)
            self
        }
    }
}
