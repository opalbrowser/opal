import Foundation
import Network

/// The network coming back, said once each time it does, for an ask at once.
final class NetworkBack: @unchecked Sendable {
    private let monitor = NWPathMonitor()
    private var was: NWPath.Status?

    init(back: @escaping @Sendable () -> Void) {
        monitor.pathUpdateHandler = { [weak self] path in
            guard let self else { return }
            defer { was = path.status }
            if path.status == .satisfied, let was, was != .satisfied { back() }
        }
        monitor.start(queue: DispatchQueue(label: "opal.network.back", qos: .utility))
    }

    func stop() { monitor.cancel() }
}
