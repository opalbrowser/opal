#!/usr/bin/env python3
"""Exercise native handoff through a synthetic extension in an isolated Opal.

Usage: python3 Tests/Fixtures/NativeHostLifecycle/port.py /absolute/Opal.app
Only this script's extension and native hosts are installed. Genuine password
managers are never opened or contacted. Leaves world and logs for inspection.

The ordinary Opal ID requires its named test-world extension store. The reserved
app.opal.quitfixture.dev ID belongs only to synthetic fixtures: its startup
default container is owned by that disposable ID, and this run creates a fresh
UUID sign-in space before installing the extension. Neither mode qualifies the
owner's signed package. Store identity is checked before installation and again
from the loaded extension's actual storage path. A fifth port stays live through
ordinary application quit; its child must be gone before emergency cleanup.
"""
import json
import os
import plistlib
from pathlib import Path
import signal
import socket
import subprocess
import sys
import tempfile
import time
import uuid

LEGACY_BUNDLE_ID = 'app.opal.browser'
DISPOSABLE_BUNDLE_ID = 'app.opal.quitfixture.dev'


def bundle_mode(bundle_id):
    if bundle_id == LEGACY_BUNDLE_ID: return 'named-test-world'
    if bundle_id == DISPOSABLE_BUNDLE_ID: return 'disposable-space-uuid'
    raise ValueError('Unapproved fixture bundle identity: ' + bundle_id)


def probe_identifier(world, kind):
    value = 2166136261
    for byte in world.encode('utf-8'):
        value = ((value ^ byte) * 16777619) & 0xffffffff
    return f'5E4C{value >> 16:04X}-{value & 0xffff:04X}-4000-8000-{kind:012X}'


def extension_store_identity(bundle_id, world, storage_root, sign_in, home=None):
    mode = bundle_mode(bundle_id)
    if mode == 'named-test-world':
        assert sign_in == 'shared', ('legacy mode requires the named shared test store', sign_in)
        expected = probe_identifier(world, 2)
    else:
        assert sign_in != 'shared', 'disposable mode requires a fresh UUID sign-in'
        identifier = uuid.UUID(sign_in)
        assert identifier.version == 4, ('fresh sign-in must be a random UUID', sign_in)
        expected = str(identifier).upper()
    home = Path(os.path.abspath(home if home is not None else Path.home()))
    root = Path(os.path.abspath(storage_root))
    allowed = [
        home / 'Library/WebKit' / bundle_id / 'WebExtensions',
        home / 'Library/Containers' / bundle_id / 'Data/Library/WebKit' / bundle_id / 'WebExtensions',
        home / 'Library/Containers' / bundle_id / 'Data/Library/WebKit/WebExtensions',
    ]
    # Reject another bundle or Default before resolving any filesystem path.
    assert root.parent in allowed and root.name.upper() == expected, ('unexpected extension storage identity', str(root), expected)
    assert root.resolve() == root, ('extension storage escapes its owned path through a symlink', str(root))
    return {'mode': mode, 'bundleID': bundle_id, 'signIn': sign_in, 'identifier': expected,
            'root': str(root), 'ownerPackageQualified': False}


app = Path(sys.argv[1]).resolve()
with (app / 'Contents/Info.plist').open('rb') as infoFile:
    bundleID = plistlib.load(infoFile)['CFBundleIdentifier']
isolationMode = bundle_mode(bundleID)
world = 'opal-c3-port-' + uuid.uuid4().hex[:8]
folder = Path.home() / 'Library/Application Support' / ('Opal (' + world + ')')
work = Path(tempfile.mkdtemp(prefix='opal-c3-port-'))
log = work / 'hosts.jsonl'
folder.mkdir(parents=True)
registered = folder / 'NativeMessagingHosts'
registered.mkdir()
extension = work / 'extension'
extension.mkdir()
(extension / 'manifest.json').write_text(json.dumps({
    'manifest_version': 3, 'name': 'Opal C3 Synthetic Native Port', 'version': '1.0',
    'permissions': ['nativeMessaging'],
}))
(extension / 'probe.html').write_text('<!doctype html><title>Synthetic native port</title><script src="probe.js"></script>')
(extension / 'probe.js').write_text('''
window.c3 = {messages: [], ends: 0};
window.c3Open = () => {
    window.c3port = chrome.runtime.connectNative('app.opal.synthetic.c3');
    window.c3port.onMessage.addListener(m => window.c3.messages.push(m));
    window.c3port.onDisconnect.addListener(() => {window.c3.ends++; window.c3.error = chrome.runtime.lastError?.message || '';});
    return true;
};
''')
host = work / 'host.py'
host.write_text('''#!/usr/bin/python3 -I
import json, os, signal, struct, sys, time
LOG = ''' + repr(str(log)) + '''
def note(role):
    with open(LOG, 'a') as f: f.write(json.dumps({'role': role, 'pid': os.getpid(), 'group': os.getpgrp()}) + '\\n')
note('parent')
if os.fork() == 0:
    os.setsid()
    if os.fork() != 0: os._exit(0)
    signal.signal(signal.SIGTERM, signal.SIG_IGN)
    note('child')
    while True:
        head = sys.stdin.buffer.read(4)
        if len(head) < 4: break
        m = json.loads(sys.stdin.buffer.read(struct.unpack('<I', head)[0]))
        data = json.dumps({'echo': m['n'], 'from': os.getpid()}).encode()
        sys.stdout.buffer.write(struct.pack('<I', len(data)) + data)
        sys.stdout.buffer.flush()
    while True: time.sleep(60)
time.sleep(0.05)
''')
host.chmod(0o755)

def ask(verb, **args):
    with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as client:
        client.settimeout(20)
        client.connect(str(folder / 'bench.sock'))
        client.sendall((json.dumps({'do': verb, **args}) + '\n').encode())
        result = b''
        while b'\n' not in result:
            chunk = client.recv(65536)
            if not chunk: break
            result += chunk
    reply = json.loads(result.split(b'\n')[0])
    if 'error' in reply: raise RuntimeError(reply)
    return reply

def wait(predicate, seconds=15):
    until = time.monotonic() + seconds
    while time.monotonic() < until:
        try:
            value = predicate()
            if value: return value
        except (FileNotFoundError, ConnectionRefusedError):
            pass
        time.sleep(0.05)
    raise AssertionError('condition timed out')

def notes():
    return [json.loads(line) for line in log.read_text().splitlines()] if log.exists() else []

def alive(pid):
    try: os.kill(pid, 0); return True
    except ProcessLookupError: return False

def evaluate(js): return ask('eval', id=tab, js=js).get('value')

env = dict(os.environ, OPAL_PROBE=world, OPAL_SWITCH_ISOLATE_WEBKIT='1', OPAL_ENGINE='webkit', OPAL_HEADLESS='1')
subprocess.run(['/usr/bin/defaults', 'write', 'app.opal.browser.test.' + world, 'bench', '-bool', 'true'], check=True)
print(json.dumps({'world': world, 'folder': str(folder), 'evidence': str(work), 'app': str(app), 'bundleID': bundleID, 'isolationMode': isolationMode, 'ownerPackageQualified': False}), flush=True)
with open(work / 'app.log', 'w') as appLog:
    process = subprocess.Popen([str(app / 'Contents/MacOS/opal')], env=env, stdout=appLog, stderr=subprocess.STDOUT)
    try:
        wait(lambda: (folder / 'bench.sock').exists(), 60)
        signIn = 'shared'
        if isolationMode == 'disposable-space-uuid':
            spaceName = 'C3 Native ' + uuid.uuid4().hex[:8]
            ask('space', new=spaceName, own=True, to=spaceName, on=True)
            space = wait(lambda: next((item for item in ask('spaces')['spaces']
                                      if item['name'] == spaceName and item['own'] and item['current']), None))
            signIn = space['id']
        def selected_store():
            report = ask('ext-sign-ins')
            if report['here'].lower() != signIn.lower(): return None
            return next((item for item in report['signIns'] if item['signIn'].lower() == signIn.lower()), None)
        selected = wait(selected_store)
        identity = extension_store_identity(bundleID, world, selected['storage'], signIn)
        print(json.dumps({'verifiedBeforeInstall': identity}), flush=True)
        ask('ext-folder', path=str(extension), yes=True, give=['nativeMessaging'])
        def installed_fixture():
            report = ask('extensions')
            assert report['signIn'].lower() == signIn.lower(), 'active extension controller changed'
            return next((item for item in report['extensions']
                         if item['name'] == 'Opal C3 Synthetic Native Port' and item['loaded']), None)
        loaded = wait(installed_fixture, 60)
        extensionID = loaded['id']
        storage = loaded['storage']
        assert Path(storage).name == extensionID, ('extension storage names another extension', storage)
        loadedIdentity = extension_store_identity(bundleID, world, Path(storage).parent, signIn)
        assert loadedIdentity == identity, ('extension moved to another storage identity', identity, loadedIdentity)
        print(json.dumps({'extension': extensionID, 'isolatedStorage': storage, 'storageIdentity': loadedIdentity}), flush=True)
        (registered / 'app.opal.synthetic.c3.json').write_text(json.dumps({
            'name': 'app.opal.synthetic.c3', 'description': 'Synthetic handoff regression',
            'path': str(host), 'type': 'stdio', 'allowed_origins': ['chrome-extension://' + extensionID + '/'],
        }))
        tab = ask('ext-page', id=extensionID, path='probe.html')['id']
        wait(lambda: evaluate('typeof window.c3Open') == 'function')
        for n in range(3):
            before = len([note for note in notes() if note['role'] == 'child'])
            endsBefore = evaluate('window.c3.ends')
            assert evaluate('window.c3Open()') is True
            child = wait(lambda: ([note for note in notes() if note['role'] == 'child'][before:] or [None])[0])
            time.sleep(2)
            assert evaluate('window.c3.ends') == endsBefore
            evaluate('window.c3port.postMessage({n:' + str(n) + '}); true')
            reply = wait(lambda: evaluate('window.c3.messages[' + str(n) + ']'))
            assert reply == {'echo': n, 'from': child['pid']}, reply
            evaluate('window.c3port.disconnect(); true')
            wait(lambda: not alive(child['pid']), 5)
            print(json.dumps({'round': n, 'reply': reply, 'childReaped': True}), flush=True)
        # Context unload owns a live port even if WebKit omits disconnect.
        evaluate('window.c3Open()')
        child = wait(lambda: ([note for note in notes() if note['role'] == 'child'][3:] or [None])[0])
        ask('ext-enable', id=extensionID, on=False)
        wait(lambda: not alive(child['pid']), 5)
        print(json.dumps({'ownerUnloaded': True, 'childReaped': True}), flush=True)
        assert all(not alive(note['pid']) for note in notes()), notes()
        # Re-enable into a new page, then leave its port live for the actual
        # applicationWillTerminate -> ExtensionNative.stopAll route.
        ask('ext-enable', id=extensionID, on=True)
        wait(installed_fixture, 60)
        tab = ask('ext-page', id=extensionID, path='probe.html')['id']
        wait(lambda: evaluate('typeof window.c3Open') == 'function')
        before = len([note for note in notes() if note['role'] == 'child'])
        assert before == 4, ('unexpected native connection count before quit', before)
        assert evaluate('window.c3Open()') is True
        child = wait(lambda: ([note for note in notes() if note['role'] == 'child'][before:] or [None])[0])
        evaluate('window.c3port.postMessage({n:4}); true')
        reply = wait(lambda: evaluate('window.c3.messages[0]'))
        assert reply == {'echo': 4, 'from': child['pid']}, reply
        parent = [note for note in notes() if note['role'] == 'parent'][-1]
        wait(lambda: not alive(parent['pid']))
        assert alive(child['pid']) and evaluate('window.c3.ends') == 0, 'quit probe lost its live port'
        assert process.poll() is None, 'app exited before the live-port quit request'
        print(json.dumps({'quittingWithLivePort': True, 'child': child['pid'], 'reply': reply}), flush=True)
        try:
            ask('quit-ask', yes=True)
        except (json.JSONDecodeError, ConnectionResetError, BrokenPipeError):
            # Termination can close the bench socket before it sends JSON.
            # Normal process exit and child reaping below still must pass.
            pass
        exitCode = process.wait(timeout=10)
        assert exitCode == 0, ('app did not exit normally through quit', exitCode)
        wait(lambda: not alive(child['pid']), 5)
        assert all(not alive(note['pid']) for note in notes()), notes()
        print(json.dumps({'passed': True, 'nativeConnections': 5, 'strays': 0,
                          'quitReapedChild': True, 'appExitCode': exitCode}), flush=True)
    finally:
        # Every qualification assertion precedes this emergency cleanup.
        if process.poll() is None:
            try: ask('quit-ask', yes=True)
            except Exception: process.terminate()
            try: process.wait(timeout=10)
            except subprocess.TimeoutExpired: process.kill(); process.wait()
        for note in notes():
            if alive(note['pid']): os.kill(note['pid'], signal.SIGKILL)
