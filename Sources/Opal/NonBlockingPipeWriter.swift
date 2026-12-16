import Darwin
import Foundation
import OpalStore

// Adapted from upstream's pull request 1265 by NikAtNight, Apache-2.0 licensed
// (THIRD_PARTY_NOTICES.md).

/// A helper's ordered stdin, bounded while it is starting or busy. Every
/// chunk is nonblocking and covered by the provider's current permission.
final class NonBlockingPipeWriter: @unchecked Sendable {
    private let lock = NSLock()
    private let handle: FileHandle
    private let fd: Int32
    private let permission: ProviderLaunchPermit
    private let admission: AIUse.RequestPermit?
    private let onFailure: @Sendable () -> Void
    private let queue = DispatchQueue(label: "opal.helper.write", qos: .utility)
    private var source: DispatchSourceWrite?
    private var suspended = true
    private var pending: [Data] = []
    private var queuedBytes = 0
    private var offset = 0
    private var closed = false
    private var observer: NSObjectProtocol?
    private static let maximumBytes = 4 << 20
    private static let maximumMessages = 256

    init(handle: FileHandle, permission: ProviderLaunchPermit, admission: AIUse.RequestPermit? = nil, onFailure: @escaping @Sendable () -> Void) {
        self.handle = handle
        fd = handle.fileDescriptor
        self.permission = permission
        self.admission = permission.tidy ? nil : (admission ?? AIUse.requestPermit(in: permission.settings))
        self.onFailure = onFailure
        let flags = fcntl(fd, F_GETFL)
        guard (permission.tidy || self.admission != nil), flags >= 0, fcntl(fd, F_SETFL, flags | O_NONBLOCK) == 0,
              fcntl(fd, F_SETNOSIGPIPE, 1) == 0 else {
            closed = true
            try? handle.close()
            return
        }
        let source = DispatchSource.makeWriteSource(fileDescriptor: fd, queue: queue)
        source.setEventHandler { [weak self] in self?.drain() }
        source.setCancelHandler { [handle] in try? handle.close() }
        self.source = source
        if !permission.tidy {
            // Also cancel synchronously if the setting changes off-main.
            // AIUse.set returns only after any chunk in progress has ended.
            observer = NotificationCenter.default.addObserver(forName: AIUse.changed, object: nil, queue: nil) { [weak self] _ in
                guard let self else { return }
                if !self.permission.valid || self.admission?.valid == false {
                    self.close(notify: true)
                }
            }
        }
    }

    /// Reserve bytes before dispatching, so queued closures cannot bypass
    /// the bound. False asks the owner to end the helper and its waiters.
    func enqueue(_ data: Data) -> Bool {
        lock.withLock {
            guard !closed, queuedBytes + data.count <= Self.maximumBytes,
                  pending.count < Self.maximumMessages else { return false }
            pending.append(data)
            queuedBytes += data.count
            if suspended, let source { suspended = false; source.resume() }
            return true
        }
    }

    func cancel() { close(notify: false) }

    private func drain() {
        lock.lock()
        guard !closed else { lock.unlock(); return }
        var failed = false
        var sent = 0
        while !pending.isEmpty, sent < 256 * 1024 {
            if pending[0].isEmpty { pending.removeFirst(); continue }
            var count = -1
            var failure: Int32 = 0
            var aiOff = false
            let allowed = permission.perform {
                let write = {
                    count = self.pending[0].withUnsafeBytes { bytes in
                        Darwin.write(self.fd, bytes.baseAddress!.advanced(by: self.offset), min(bytes.count - self.offset, 64 * 1024))
                    }
                    failure = errno
                }
                if let admission { aiOff = !admission.perform(write) }
                else if permission.tidy { write() }
                else { aiOff = true }
            }
            guard allowed, !aiOff else { failed = true; break }
            if count > 0 {
                if offset == 0 { ConsentAudit.record("provider.helper-message") }
                offset += count
                sent += count
                if offset == pending[0].count { queuedBytes -= pending.removeFirst().count; offset = 0 }
            } else if count < 0, failure == EINTR {
                continue
            } else {
                failed = count == 0 || (failure != EAGAIN && failure != EWOULDBLOCK)
                break
            }
        }
        if pending.isEmpty, let source { suspended = true; source.suspend() }
        lock.unlock()
        if failed { close(notify: true) }
    }

    private func close(notify: Bool) {
        let changed = lock.withLock {
            guard !closed else { return false }
            closed = true
            pending = []
            queuedBytes = 0
            offset = 0
            if let source {
                source.cancel()
                if suspended { suspended = false; source.resume() }
                self.source = nil
            }
            return true
        }
        if changed, notify { onFailure() }
    }

    deinit {
        if let observer { NotificationCenter.default.removeObserver(observer) }
        cancel()
    }
}
