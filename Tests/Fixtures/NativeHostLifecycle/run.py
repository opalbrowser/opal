#!/usr/bin/env python3
"""Compile actual Opal HostPipe and its synthetic XCTest cases without the app.

No WebKit store, preference or installed host is opened. Both named probe flags
must still be supplied, as required for native test discovery and execution.
"""
import os
from pathlib import Path
import subprocess
import signal
import tempfile

assert os.environ.get('OPAL_PROBE'), 'Set fresh named OPAL_PROBE'
assert os.environ.get('OPAL_SWITCH_ISOLATE_WEBKIT') == '1', 'Set OPAL_SWITCH_ISOLATE_WEBKIT=1'
root = Path(__file__).resolve().parents[3]
source = Path(os.environ.get('OPAL_NATIVE_SOURCE', root / 'Sources/Opal/ExtensionNative.swift')).read_text()
source = source[source.index('/// One host program'):]
launch = (root / 'Sources/OpalStore/ProcessLaunch.swift').read_text()
tests = (root / 'Tests/OpalTests/ExtensionNativeLifecycleTests.swift').read_text().replace('@testable import Opal', '')
stub = '''import Foundation
import Darwin
enum LaunchJournal { static func record(_ phase: String, target: URL?, child: Int32? = nil) {} }
enum ExtensionNative {
    struct Refused: LocalizedError {
        let why: String
        var errorDescription: String? { why }
    }
}
'''
with tempfile.TemporaryDirectory(prefix='opal-native-tests-') as scratch:
    scratch = Path(scratch)
    code = stub + launch + '\n' + source + '\n' + tests + '\nlet suite = XCTestSuite(name: \"Synthetic native lifecycle\")\nfor test in ExtensionNativeLifecycleTests.defaultTestSuite.tests {\n    if let filter = ProcessInfo.processInfo.environment[\"OPAL_C3_FILTER\"], !test.name.contains(filter) { continue }\n    suite.addTest(test)\n}\nsuite.run()\nexit(suite.testRun!.hasSucceeded ? 0 : 1)\n'
    swift = scratch / 'main.swift'
    swift.write_text(code)
    exe = scratch / 'native-tests'
    platform = subprocess.check_output(['xcrun', '--show-sdk-platform-path'], text=True).strip()
    frameworks = str(Path(platform) / 'Developer/Library/Frameworks')
    subprocess.run(['xcrun', 'swiftc', '-swift-version', '5', '-F', frameworks, '-I', str(Path(platform) / 'Developer/usr/lib'), '-L', str(Path(platform) / 'Developer/usr/lib'), '-Xlinker', '-rpath', '-Xlinker', str(Path(platform) / 'Developer/usr/lib'), '-Xlinker', '-rpath', '-Xlinker', frameworks, str(swift), '-o', str(exe)], check=True)
    fixtureRoot = scratch / 'hosts'
    try:
        subprocess.run([str(exe)], env=dict(os.environ, OPAL_C3_FIXTURE_ROOT=str(fixtureRoot)), check=True)
    finally:
        # Also clean synthetic children when a regression aborts XCTest.
        for file in fixtureRoot.glob('opal-native-*/*.pid'):
            try: os.kill(int(file.read_text()), signal.SIGKILL)
            except ProcessLookupError: pass
