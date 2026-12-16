#!/usr/bin/env python3
"""Compile real WarmClaude, provider admission and AIUse with synthetic adapters.

Adapters replace discovery, profile location and process cleanup, never the
writer, consent locks, AIUse epochs or main-actor callback flow under test.
"""
import os
from pathlib import Path
import subprocess
import tempfile

assert os.environ.get('OPAL_PROBE')
assert os.environ.get('OPAL_SWITCH_ISOLATE_WEBKIT') == '1'
root = Path(__file__).resolve().parents[3]
source = Path(os.environ.get('OPAL_WARM_SOURCE', root / 'Sources/Opal/WarmClaude.swift')).read_text()
tests = (root / 'Tests/OpalTests/WarmClaudeWriteTests.swift').read_text().replace('@testable import Opal', '').replace('import OpalStore', '')
if 'resolveLaunch' not in source:
    tests = tests.replace(', consent: fixture.consent,\n                          resolveLaunch: { launch }', '').replace('return WarmClaude(room: room', '_ = launch\n        return WarmClaude(room: room')
fixture = (root / 'Tests/OpalTests/IsolatedProviderConsent.swift').read_text().replace('@testable import Opal', '').replace('import OpalStore', '')
stubs = r'''
import Foundation
import Darwin
public enum Store {
    public static var settings = UserDefaults(suiteName: "opal-e2-unused-" + UUID().uuidString)!
    static func file(_ path: String) -> URL { URL(fileURLWithPath: ProcessInfo.processInfo.environment["OPAL_E2_FIXTURE_ROOT"]!).appendingPathComponent(path) }
}
enum AppleModelAccess { static let changed = Notification.Name("OpalE2AppleChanged") }
enum ConsentAudit {
    private static let lock = NSLock()
    private static var counts: [String: Int] = [:]
    static func record(_ event: String) { lock.withLock { counts[event, default: 0] += 1 } }
    static func snapshot() -> [String: Int] { lock.withLock { counts } }
}
enum LaunchJournal { static func record(_ phase: String, target: URL?, child: Int32? = nil) {} }
enum AgentPlan { static let clis = ["claude"] }
@MainActor final class ProviderConsent {
    static var shared = ProviderConsent(settings: Store.settings, history: [])
    let settings: UserDefaults
    let authority = UUID().uuidString
    init(settings: UserDefaults, history: [String]) { self.settings = settings; Store.settings = settings }
    func grant(_ cli: String) { settings.set([cli], forKey: "agents.explicit-connections.v1"); settings.set(UUID().uuidString, forKey: "agents.connection-generation." + cli); Self.shared = self }
    func allows(_ cli: String) -> Bool { (settings.stringArray(forKey: "agents.explicit-connections.v1") ?? []).contains(cli) }
    func permit(_ cli: String) -> ProviderLaunchPermit? {
        guard allows(cli) else { return nil }
        return ProviderLaunchPermit(authority: authority, cli: cli, epoch: settings.string(forKey: "agents.connection-generation." + cli)!, settings: settings)
    }
    func cancelConnections() {}
    func revoke(_ cli: String) { settings.set([], forKey: "agents.explicit-connections.v1"); ProviderLaunchPermit.revoke(authority, cli: cli) }
}
struct AgentLaunch {
    let binary: String
    let env: [String: String]
    static var fixture: AgentLaunch?
    init(cli: String, binary: String, account: String?, env: [String: String]) { self.binary = binary; self.env = env; Self.fixture = self }
    static func environment() async -> [String: String] { [:] }
    static func resolve(_ cli: String, in env: [String: String]) -> AgentLaunch? { fixture }
}
enum Agents { static func throughShell(_ process: Process, _ binary: String, _ args: [String]) { process.executableURL = URL(fileURLWithPath: binary); process.arguments = [] } }
enum AgentCopies { static func environment(for binary: String, base: [String: String]) -> [String: String] { base } }
enum Shell {
    static func end(_ process: Process, grace: TimeInterval) {
        guard process.isRunning else { return }
        process.terminate()
        DispatchQueue.global().asyncAfter(deadline: .now() + grace) { if process.isRunning { kill(process.processIdentifier, SIGKILL) } }
    }
}
'''
with tempfile.TemporaryDirectory(prefix='opal-warm-tests-') as scratch:
    scratch = Path(scratch)
    helper = Path(os.environ.get('OPAL_WRITER_SOURCE', root / 'Sources/Opal/NonBlockingPipeWriter.swift'))
    code = stubs
    for path in ['Sources/OpalStore/AIUse.swift', 'Sources/OpalStore/ProcessLaunch.swift', 'Sources/Opal/ProviderLaunchPermit.swift']:
        actual = Path(os.environ.get('OPAL_AIUSE_SOURCE', root / path)) if path.endswith('/AIUse.swift') else root / path
        code += '\n' + actual.read_text()
    code += '\n' + source + '\n' + (helper.read_text() if helper.exists() else '') + '\n' + fixture + '\n' + tests
    code += '''
let suite = XCTestSuite(name: "Synthetic helper writes")
for test in WarmClaudeWriteTests.defaultTestSuite.tests {
    if let filter = ProcessInfo.processInfo.environment["OPAL_E2_FILTER"], !test.name.contains(filter) { continue }
    suite.addTest(test)
}
suite.run()
exit(suite.testRun!.hasSucceeded ? 0 : 1)
'''
    swift = scratch / 'main.swift'
    swift.write_text(code.replace('import OpalStore', ''))
    exe = scratch / 'warm-tests'
    platform = Path(subprocess.check_output(['xcrun', '--show-sdk-platform-path'], text=True).strip())
    frameworks = platform / 'Developer/Library/Frameworks'
    library = platform / 'Developer/usr/lib'
    subprocess.run(['xcrun', 'swiftc', '-swift-version', '5', '-F', str(frameworks), '-I', str(library), '-L', str(library), '-Xlinker', '-rpath', '-Xlinker', str(library), '-Xlinker', '-rpath', '-Xlinker', str(frameworks), str(swift), '-o', str(exe)], check=True)
    subprocess.run([str(exe)], env=dict(os.environ, OPAL_E2_FIXTURE_ROOT=str(scratch)), check=True)
