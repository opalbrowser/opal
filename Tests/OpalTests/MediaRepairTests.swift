import AppKit
import Network
import Testing
import WebKit
@testable import Opal

/// A real WebKit page and a server on this Mac that answers as the sites
/// that break do: the whole file, unsized, whatever range was asked for.
@MainActor @Suite(.serialized)
struct MediaRepairTests {
    /// 64 by 64, one second, H.264 baseline, the index before the pictures.
    static let clip = Data(base64Encoded: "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")!

    @Test func anUnsizedVideoPlaysAndThePageIsToldOfNoError() async throws {
        let seen = try await run("/page?file=/unsized.mp4")
        #expect(seen.state == "plays 64")
        #expect(seen.errors == 0, "The page's own error handler must not swap in its failure before the repair")
    }

    @Test func anUnsizedVideoInASourceElementPlays() async throws {
        let seen = try await run("/page?file=/unsized.mp4&as=source")
        #expect(seen.state == "plays 64")
        #expect(seen.errors == 0)
    }

    @Test func aFileTheServerRangesButNothingPlaysStillTellsThePage() async throws {
        let seen = try await run("/page?file=/ranged-noise.mp4")
        #expect(seen.state == "error 4")
        #expect(seen.errors == 1, "Told once, as without the repair")
    }

    @Test func anUnsizedFileThatIsNoMediaStillTellsThePage() async throws {
        let seen = try await run("/page?file=/words.mp4")
        #expect(seen.state == "error 4")
        #expect(seen.errors == 1)
    }

    @Test func aVideoPastTheLimitStillTellsThePage() async throws {
        let seen = try await run("/page?file=/unsized.mp4", limit: 1000)
        #expect(seen.state == "error 4")
        #expect(seen.errors == 1)
    }

    @Test func aTabGetsTheRepairInEveryFrame() {
        let tab = Tab(shy: false, bench: false, factory: .webKitOnly)
        let list = PageScripts.list(for: tab, .init(host: "example.com", css: ""))
        let ours = list.first { $0.source == MediaRepair.source() }
        #expect(ours != nil)
        #expect(ours?.isForMainFrameOnly == false)
        #expect(ours?.injectionTime == .atDocumentStart)
    }

    // MARK: - the page

    private func run(_ path: String, limit: Int = MediaRepair.limit) async throws -> (state: String, errors: Int) {
        let server = try Server(Self.clip)
        defer { server.listener.cancel() }
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.mediaTypesRequiringUserActionForPlayback = []
        config.userContentController.addUserScript(WKUserScript(
            source: MediaRepair.source(limit: limit), injectionTime: .atDocumentStart, forMainFrameOnly: false, in: Web.world))
        let web = WKWebView(frame: NSRect(x: 0, y: 0, width: 320, height: 240), configuration: config)
        // In a window that is never shown: a view in none loads no media.
        let window = NSWindow(contentRect: web.frame, styleMask: [.borderless], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView = web
        defer { web.stopLoading(); window.contentView = nil; window.close() }
        web.load(URLRequest(url: server.url(path)))
        var state = "waiting"
        for _ in 0..<500 where state == "waiting" || state == "loading" {
            state = (try? await web.evaluateJavaScript("window.state || 'loading'")) as? String ?? "loading"
            if state == "waiting" || state == "loading" { try await Task.sleep(for: .milliseconds(20)) }
        }
        // A late second error would be a page told twice.
        try await Task.sleep(for: .milliseconds(200))
        let errors = (try? await web.evaluateJavaScript("window.pageErrors")) as? Int ?? -1
        state = (try? await web.evaluateJavaScript("window.state")) as? String ?? state
        if state == "waiting" {
            let why = (try? await web.evaluateJavaScript("(v => 'network ' + v.networkState + ' ready ' + v.readyState + ' error ' + (v.error && v.error.code) + ' src ' + v.currentSrc)(document.getElementById('v'))")) as? String
            Issue.record("The video neither played nor failed: \(why ?? "no page")")
        }
        return (state, errors)
    }

    // MARK: - the server

    private final class Server: @unchecked Sendable {
        let listener: NWListener
        let queue = DispatchQueue(label: "media-repair-server")
        let clip: Data
        var port: UInt16 = 0

        init(_ clip: Data) throws {
            self.clip = clip
            let parameters = NWParameters.tcp
            parameters.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: NWEndpoint.Port(rawValue: 0)!)
            listener = try NWListener(using: parameters)
            let ready = DispatchSemaphore(value: 0)
            listener.stateUpdateHandler = { state in
                switch state { case .ready, .failed: ready.signal(); default: break }
            }
            listener.newConnectionHandler = { [weak self] connection in
                guard let self else { connection.cancel(); return }
                connection.start(queue: queue)
                read(connection, Data())
            }
            listener.start(queue: queue)
            guard ready.wait(timeout: .now() + 10) == .success, let assigned = listener.port else { throw URLError(.cannotConnectToHost) }
            port = assigned.rawValue
        }

        func url(_ path: String) -> URL { URL(string: "http://127.0.0.1:\(port)" + path)! }

        static func page(file: String, asSource: Bool) -> String {
            let video = asSource
                ? "<video id=v muted playsinline autoplay><source id=s src=\"\(file)\" type=\"video/mp4\"></video>"
                : "<video id=v muted playsinline autoplay src=\"\(file)\"></video>"
            return """
            <!doctype html>\(video)
            <script>
            window.pageErrors = 0; window.state = 'waiting';
            const v = document.getElementById('v'), s = document.getElementById('s');
            const failed = () => { window.pageErrors++; window.state = 'error ' + (v.error ? v.error.code : 4); };
            v.addEventListener('error', failed);
            if (s) s.addEventListener('error', failed);
            v.addEventListener('loadeddata', () => { window.state = 'plays ' + v.videoWidth; });
            </script>
            """
        }

        func read(_ connection: NWConnection, _ prior: Data) {
            connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] bytes, _, done, error in
                guard let self else { return connection.cancel() }
                let data = prior + (bytes ?? Data())
                guard let end = data.range(of: Data("\r\n\r\n".utf8)), let head = String(data: data[..<end.lowerBound], encoding: .utf8) else {
                    if !done && error == nil { read(connection, data) } else { connection.cancel() }
                    return
                }
                let target = head.split(separator: " ").dropFirst().first.map(String.init) ?? "/"
                let path = target.split(separator: "?").first.map(String.init) ?? target
                let response: Data
                switch path {
                case "/page":
                    let query = URLComponents(string: "http://x" + target)?.queryItems ?? []
                    let file = query.first { $0.name == "file" }?.value ?? "/unsized.mp4"
                    let body = Data(Self.page(file: file, asSource: query.contains { $0.name == "as" }).utf8)
                    response = Self.sized("200 OK", "Content-Type: text/html\r\n", body)
                case "/unsized.mp4":
                    // What the sites that break send: no length, and the
                    // whole file whatever range was asked for.
                    response = Self.unsized("video/mp4", clip)
                case "/words.mp4":
                    response = Self.unsized("text/html", Data(repeating: 0x61, count: 4096))
                case "/ranged-noise.mp4":
                    // A server that does ranges, and a file nothing can play.
                    let noise = Data(repeating: 0x5A, count: 8192)
                    var from = 0, to = noise.count - 1
                    if let line = head.split(separator: "\r\n").first(where: { $0.lowercased().hasPrefix("range:") }),
                       let spec = line.split(separator: "=").last {
                        let ends = spec.split(separator: "-", omittingEmptySubsequences: false)
                        from = Int(ends.first ?? "") ?? 0
                        to = min(Int(ends.count > 1 ? ends[1] : "") ?? to, noise.count - 1)
                        response = Self.sized("206 Partial Content",
                            "Content-Type: video/mp4\r\nAccept-Ranges: bytes\r\nContent-Range: bytes \(from)-\(to)/\(noise.count)\r\n",
                            noise.subdata(in: from..<(to + 1)))
                    } else {
                        response = Self.sized("200 OK", "Content-Type: video/mp4\r\nAccept-Ranges: bytes\r\n", noise)
                    }
                default:
                    response = Self.sized("404 Not Found", "Content-Type: text/plain\r\n", Data())
                }
                connection.send(content: response, completion: .contentProcessed { _ in connection.cancel() })
            }
        }

        static func sized(_ status: String, _ fields: String, _ body: Data) -> Data {
            Data("HTTP/1.1 \(status)\r\n\(fields)Content-Length: \(body.count)\r\nConnection: close\r\n\r\n".utf8) + body
        }

        static func unsized(_ type: String, _ body: Data) -> Data {
            var out = Data("HTTP/1.1 200 OK\r\nContent-Type: \(type)\r\nTransfer-Encoding: chunked\r\nConnection: close\r\n\r\n".utf8)
            out += Data(String(body.count, radix: 16).utf8) + Data("\r\n".utf8) + body + Data("\r\n0\r\n\r\n".utf8)
            return out
        }
    }
}
