import AppKit
import Combine

/// Which codes offered here were already entered, so a code goes in once.
@MainActor
final class MailCodeState: ObservableObject {
    static let shared = MailCodeState()
    @Published private(set) var revision = 0
    private var uses = Set<String>()

    /// A page started or stopped waiting for a code (Tab.waitingCode).
    static let codeBoxMoved = PassthroughSubject<Void, Never>()

    /// Told on the next turn of the main loop: a page can be built while a view is drawn.
    static func boxMoved() {
        DispatchQueue.main.async { codeBoxMoved.send() }
    }
    private var boxes: AnyCancellable?

    init() {
        boxes = Self.codeBoxMoved.sink { [weak self] in self?.revision &+= 1 }
    }

    /// The clipboard no longer holds the code copied.
    func clipboardMoved() { revision &+= 1 }

    func available(_ code: SentCode) -> Bool {
        if code.made { return true }
        return !uses.contains(code.id)
    }

    func used(_ code: SentCode, site: String) {
        guard !code.made else { return }
        guard uses.insert(code.id).inserted else { return }
        revision &+= 1
    }
}

@MainActor
extension CodeClip {
    static let shared = CodeClip(onUse: { MailCodeState.shared.used($0, site: $1) },
                                 canKeep: { MailCodeState.shared.available($0) },
                                 onForget: { MailCodeState.shared.clipboardMoved() })
}
