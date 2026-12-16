import SwiftUI

// What every section of the Library is made of, so they read as one thing:
// a title with what it offers beside it, a line under it, the search field,
// chips to narrow the list, the label over each day, the rows, and what a
// section says when it has nothing to list. Sizes and type are the
// design's. The days themselves are named in LibraryDays.swift
// (LibraryBuckets).
//
// Ported from the earlier Opal
// (search-browser/Sources/Opal/LibraryParts.swift), on this browser's tokens.

/// A section's title, 22 points semibold, with what it offers on the right,
/// and a line under it when there is one to say.
struct LibraryHeader<Trailing: View>: View {
    let title: String
    var subtitle: String? = nil
    @ViewBuilder var trailing: () -> Trailing

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 10) {
                Text(title)
                    .font(.system(size: 22, weight: .semibold))
                    .foregroundStyle(Palette.ink)
                    .lineLimit(1)
                Spacer(minLength: 8)
                trailing()
            }
            .frame(height: 32)
            if let subtitle, !subtitle.isEmpty {
                Text(subtitle)
                    .font(.system(size: 12.5))
                    .foregroundStyle(Palette.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

extension LibraryHeader where Trailing == EmptyView {
    init(title: String, subtitle: String? = nil) {
        self.init(title: title, subtitle: subtitle) { EmptyView() }
    }
}

/// The search field in a section's header, 30 high and 240 wide.
struct LibrarySearch: View {
    @Binding var text: String
    let prompt: String
    @FocusState private var typing: Bool

    static let width: CGFloat = 240

    var body: some View {
        HStack(spacing: 6) {
            Symbol("magnifyingglass", size: 12)
                .foregroundStyle(Palette.muted)
            TextField("", text: $text, prompt: Text(prompt).foregroundStyle(Palette.muted))
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .foregroundStyle(Palette.ink)
                .focused($typing)
                .accessibilityLabel(prompt)
            if !text.isEmpty {
                Button { text = "" } label: {
                    Symbol("xmark.circle.fill", size: 12)
                        .foregroundStyle(Palette.faint)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear")
            }
        }
        .padding(.horizontal, 10)
        .frame(width: Self.width, height: 30)
        .background {
            RoundedRectangle(cornerRadius: Radius.control, style: .continuous)
                .fill(Palette.ink.opacity(0.05))
        }
        .overlay {
            RoundedRectangle(cornerRadius: Radius.control, style: .continuous)
                .strokeBorder(Palette.ink.opacity(0.09), lineWidth: 1)
        }
        // The keys are the search's as the section comes up, a turn after
        // the window let go of whatever had them (Browser.openLibrary).
        .onAppear { DispatchQueue.main.async { typing = true } }
    }
}

/// A chip that narrows the list: lit when chosen, a faint gray otherwise.
struct LibraryChip: View {
    let title: String
    let on: Bool
    let pick: () -> Void

    @State private var hovering = false

    init(_ title: String, on: Bool, pick: @escaping () -> Void) {
        self.title = title
        self.on = on
        self.pick = pick
    }

    var body: some View {
        Button(action: pick) {
            Text(title)
                .lineLimit(1)
                .font(.system(size: 12, weight: on ? .medium : .regular))
                .foregroundStyle(on ? Palette.ink : Palette.muted)
                .padding(.horizontal, 10)
                .frame(height: 26)
                .background {
                    RoundedRectangle(cornerRadius: Radius.control, style: .continuous)
                        .fill(Palette.ink.opacity(on ? 0.15 : hovering ? 0.08 : 0.05))
                }
                .contentShape(RoundedRectangle(cornerRadius: Radius.control, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityAddTraits(on ? .isSelected : [])
        .animation(Motion.quick, value: hovering)
    }
}

/// The label over a group of rows: a day, "In progress", "Rules".
struct LibraryLabel: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(Palette.muted)
    }
}

/// A row's ground: nothing at rest, a faint gray under the pointer.
struct LibraryRowGround: ViewModifier {
    let lit: Bool

    func body(content: Content) -> some View {
        content
            .padding(.horizontal, 10)
            .background {
                RoundedRectangle(cornerRadius: Radius.control, style: .continuous)
                    .fill(lit ? Palette.ink.opacity(0.06) : .clear)
            }
            .contentShape(Rectangle())
    }
}

extension View {
    func libraryRow(lit: Bool) -> some View { modifier(LibraryRowGround(lit: lit)) }
}

/// What a section says when there is nothing to list: its icon, a line,
/// and under it what would put something here.
struct LibraryEmpty: View {
    let symbol: String
    let title: String
    var detail: String = ""

    var body: some View {
        VStack(spacing: 8) {
            Symbol(symbol, size: 30, weight: .light)
                .foregroundStyle(Palette.muted)
            Text(title)
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(Palette.ink)
            if !detail.isEmpty {
                Text(detail)
                    .font(.system(size: 13))
                    .foregroundStyle(Palette.muted)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 380)
            }
        }
        // A little above the middle, as the design has it.
        .padding(.bottom, 80) // design: the design's own lift, an empty section's words above the middle
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
        .accessibilityElement(children: .combine)
    }
}
