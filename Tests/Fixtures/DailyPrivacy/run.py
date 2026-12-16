#!/usr/bin/env python3
"""Full Opal application smoke, disposable identity and local synthetic files."""
import http.server
import json
import os
from pathlib import Path
import plistlib
import socket
import subprocess
import sys
import tempfile
import threading
import time
import uuid

app = Path(sys.argv[1]).resolve()
info = plistlib.loads((app / 'Contents/Info.plist').read_bytes())
if info['CFBundleIdentifier'] != 'app.opal.quitfixture.dev':
    raise ValueError('Use only the owned disposable fixture identity')
world = 'opal-daily-app-' + uuid.uuid4().hex[:10]
folder = Path.home() / 'Library/Application Support' / ('Opal (' + world + ')')
work = Path(tempfile.mkdtemp(prefix=world + '-'))
downloads = work / 'downloads'
downloads.mkdir()
payloads = {kind: ('synthetic ' + kind + ' bytes\n').encode() * 1000 for kind in ('public', 'private')}
requests = []

class Page(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        requests.append(self.path)
        if self.path.startswith('/file/'):
            kind = self.path.split('/')[-1]
            data = payloads[kind]
            self.send_response(200)
            self.send_header('Content-Type', 'application/octet-stream')
            self.send_header('Content-Disposition', 'attachment; filename=' + kind + '.bin')
        else:
            data = b'<!doctype html><title>Opal local download</title><a id="file">Save</a><input id="edit">'
            self.send_response(200)
            self.send_header('Content-Type', 'text/html')
        self.send_header('Content-Length', str(len(data)))
        self.end_headers()
        self.wfile.write(data)
    def log_message(self, *_): pass

server = http.server.ThreadingHTTPServer(('127.0.0.1', 0), Page)
threading.Thread(target=server.serve_forever, daemon=True).start()
base = 'http://127.0.0.1:' + str(server.server_port)
env = dict(os.environ, OPAL_PROBE=world, OPAL_SWITCH_ISOLATE_WEBKIT='1',
           OPAL_ENGINE='webkit', OPAL_HEADLESS='1')
env.pop('OPAL_TEST_KEYCHAIN', None)
quarantine_source = work / 'quarantine.swift'
quarantine_source.write_text('''import Foundation
import CoreServices
let file = URL(fileURLWithPath: CommandLine.arguments[1])
let properties = try file.resourceValues(forKeys: [.quarantinePropertiesKey]).quarantineProperties ?? [:]
let report: [String: Any] = [
    "agent": properties[kLSQuarantineAgentNameKey as String] as? String ?? "",
    "webDownload": properties[kLSQuarantineTypeKey as String] as? String == kLSQuarantineTypeWebDownload as String,
    "hasSource": properties[kLSQuarantineDataURLKey as String] != nil,
    "hasOrigin": properties[kLSQuarantineOriginURLKey as String] != nil]
FileHandle.standardOutput.write(try JSONSerialization.data(withJSONObject: report))
''')
quarantine_probe = work / 'quarantine-probe'
subprocess.run(['swiftc', '-j', '4', str(quarantine_source), '-o', str(quarantine_probe)], env=env, check=True)
suite = 'app.opal.browser.test.' + world
for key, value in [('bench', True), ('welcomed', True), ('quit.warn', False), ('links.small', False)]:
    subprocess.run(['defaults', 'write', suite, key, '-bool', str(value).lower()], check=True)

def ask(verb, **args):
    with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as client:
        client.settimeout(12)
        client.connect(str(folder / 'bench.sock'))
        client.sendall((json.dumps(dict(do=verb, **args)) + '\n').encode())
        data = b''
        while b'\n' not in data:
            chunk = client.recv(65536)
            if not chunk: break
            data += chunk
    reply = json.loads(data.split(b'\n')[0])
    assert 'error' not in reply, reply
    return reply

def until(check, seconds=35):
    deadline = time.monotonic() + seconds
    last = None
    while time.monotonic() < deadline:
        try:
            last = check()
            if last: return last
        except (OSError, ValueError, AssertionError): pass
        time.sleep(.05)
    raise AssertionError('Timed out: ' + repr(last))

def attribute(file, name):
    read = subprocess.run(['/usr/bin/xattr', '-px', name, str(file)], capture_output=True)
    if read.returncode: raise OSError(read.stderr.decode())
    return bytes.fromhex(read.stdout.decode())

result = dict(world=world, app=str(app), bundleID=info['CFBundleIdentifier'], evidence=str(work))
stream = (work / 'app.log').open('w')
process = subprocess.Popen([str(app / 'Contents/MacOS' / info['CFBundleExecutable'])], env=env, stdout=stream, stderr=subprocess.STDOUT)
try:
    until(lambda: ask('tabs'), 60)
    ask('tidy-settings', downloads=False, titles=False, folders=False, directory=str(downloads), askWhere=False)
    before = ask('hoard')['kept']
    tabs = {}
    for kind in ('public', 'private'):
        if kind == 'public':
            # New Tab opens the address field before a Tab exists. Use
            # the real external-link path, as the quit/relaunch fixture does.
            ask('link', url=base + '/page/public')
            opened = until(lambda: next((tab for tab in ask('tabs')['tabs']
                                         if tab['url'] == base + '/page/public'), None))
            assert not opened['bench']
        else:
            opened = ask('open', url=base + '/page/private', shy=True, plain=True, fresh=True)
        tab = opened['id']
        tabs[kind] = tab
        until(lambda: ask('eval', id=tab, js='location.href').get('value') == base + '/page/' + kind)
        until(lambda: ask('eval', id=tab, js='document.readyState').get('value') == 'complete')
        assert opened.get('shy') == (kind == 'private'), opened
        script = "(()=>{const a=document.getElementById('file');a.href=" + json.dumps(base + '/file/' + kind) + ";a.download='" + kind + ".bin';a.click();return true})()"
        ask('eval', id=tab, js=script)
        file = downloads / (kind + '.bin')
        until(lambda: file.exists() and file.read_bytes() == payloads[kind])
        until(lambda: ask('hoard')['fetches'] == 0)
    state = ask('hoard')
    assert state['kept'] == before + 1, state
    assert [file['name'] for file in state['files']] == ['public.bin'], state
    quarantine = until(lambda: attribute(downloads / 'private.bin', 'com.apple.quarantine').decode())
    public_metadata = until(lambda: plistlib.loads(attribute(downloads / 'public.bin', 'com.apple.metadata:kMDItemWhereFroms')))
    assert public_metadata == [base + '/file/public', base + '/page/public'], public_metadata
    attrs = subprocess.check_output(['/usr/bin/xattr', str(downloads / 'private.bin')], text=True).splitlines()
    assert 'com.apple.metadata:kMDItemWhereFroms' not in attrs, attrs
    def quarantine_properties():
        properties = json.loads(subprocess.check_output([str(quarantine_probe), str(downloads / 'private.bin')], env=env))
        return properties if properties['agent'] == 'Opal' and properties['webDownload'] else None
    properties = until(quarantine_properties)
    assert not properties['hasSource'] and not properties['hasOrigin'], properties
    ask('eval', id=tabs['public'], js='window.close(); true')
    time.sleep(.3)
    assert any(tab['id'] == tabs['public'] for tab in ask('tabs')['tabs'])
    library = ask('library', act='open', section='downloads')['downloads']
    assert [row['name'] for row in library['rows']] == ['public.bin'], library
    result.update(passed=True, downloads=state['files'], privateBytes=len(payloads['private']),
                  privateWhereFromAbsent=True, privateQuarantine=quarantine, privateQuarantineProperties=properties, ordinaryCloseRejected=True,
                  publicWhereFrom=public_metadata, libraryRows=library['rows'], requests=requests)
    try: ask('quit-ask', yes=True)
    except (OSError, ValueError): pass
    result['appExit'] = process.wait(timeout=15)
    assert result['appExit'] == 0
    (work / 'result.json').write_text(json.dumps(result, indent=2))
    print(json.dumps(result, indent=2), flush=True)
finally:
    if process.poll() is None:
        process.kill()
        process.wait()
    stream.close()
    server.shutdown()
