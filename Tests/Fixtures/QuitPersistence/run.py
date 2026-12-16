#!/usr/bin/env python3
"""Check immediate quit/relaunch using an owned app copy and synthetic cookies.

Copy a dev app, give it CFBundleIdentifier app.opal.quitfixture.dev, and
sign that copy. Pass its absolute path to this script. --loading also checks a
committed page whose response has not finished. Every run owns fresh named
preferences, data folders, WebKit stores and a session-cookie Keychain service.
Use the project signing identity to exercise Keychain-backed persistence.
"""
import argparse
import http.server
import json
import os
import pathlib
import plistlib
import socket
import sqlite3
import subprocess
import threading
import time
import uuid

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("app", type=pathlib.Path)
parser.add_argument("--label", default="run")
parser.add_argument("--loading", action="store_true")
args = parser.parse_args()
app = args.app.resolve()
info = plistlib.loads((app / "Contents/Info.plist").read_bytes())
identity = info["CFBundleIdentifier"]
assert identity == "app.opal.quitfixture.dev", ("Use an owned fixture copy", identity)
world = "b3-" + uuid.uuid4().hex[:9]
folder = pathlib.Path.home() / "Library/Application Support" / ("Opal (" + world + ")")
evidence = pathlib.Path("/private/tmp/opal-b3-runtime") / (args.label + "-" + world)
evidence.mkdir(parents=True)
requests = []


class Page(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        requests.append({"path": self.path, "cookie": self.headers.get("Cookie", "")})
        self.send_response(200)
        if self.path.startswith("/research"):
            self.send_header("Set-Cookie", "session=synthetic-current; Path=/; HttpOnly")
            self.send_header("Set-Cookie", "lasting=synthetic-rotated; Path=/; Max-Age=86400; HttpOnly")
        prefix = b"<title>Quit fixture latest page</title><body>Local synthetic session fixture"
        # Exceed WebKit's small-response buffering so a partial document
        # commits before the deliberately delayed end of the response.
        if args.loading and self.path.startswith("/research"):
            prefix += b"x" * 32768
        self.send_header("Content-Type", "text/html")
        self.send_header("Content-Length", str(len(prefix) + len(b"</body>")))
        self.end_headers()
        try:
            self.wfile.write(prefix)
            self.wfile.flush()
            if args.loading and self.path.startswith("/research"):
                time.sleep(5)
            self.wfile.write(b"</body>")
        except (BrokenPipeError, ConnectionResetError):
            pass

    def log_message(self, *_):
        pass


server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Page)
threading.Thread(target=server.serve_forever, daemon=True).start()
base = "http://127.0.0.1:" + str(server.server_port)
env = dict(os.environ, OPAL_PROBE=world,
           OPAL_SWITCH_ISOLATE_WEBKIT="1", OPAL_TEST_KEYCHAIN="1",
           OPAL_ENGINE="webkit", OPAL_HEADLESS="1")
suite = "app.opal.browser.test." + world
for key, value in [("bench", "true"), ("welcomed", "true"),
                   ("quit.warn", "false"), ("links.small", "false")]:
    subprocess.run(["defaults", "write", suite, key, "-bool", value], check=True)


def ask(verb, **arguments):
    with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as client:
        client.settimeout(15)
        client.connect(str(folder / "bench.sock"))
        client.sendall((json.dumps({"do": verb, **arguments}) + "\n").encode())
        output = b""
        while b"\n" not in output:
            chunk = client.recv(65536)
            if not chunk:
                break
            output += chunk
    reply = json.loads(output.split(b"\n")[0])
    assert "error" not in reply, reply
    return reply


def wait(predicate, seconds=30):
    deadline = time.monotonic() + seconds
    while time.monotonic() < deadline:
        try:
            value = predicate()
            if value:
                return value
        except (OSError, ValueError):
            pass
        time.sleep(0.025)
    raise AssertionError("Condition timed out")


process = None
stream = None
service = identity + ".session-cookies.Opal (" + world + ")"


def start(round_number):
    global process, stream
    stream = open(evidence / ("app-" + str(round_number) + ".log"), "w")
    process = subprocess.Popen([str(app / "Contents/MacOS" / info["CFBundleExecutable"])],
                               env=env, stdout=stream, stderr=subprocess.STDOUT)
    wait(lambda: ask("tabs"), 60)


def quit_browser():
    began = time.monotonic()
    try:
        ask("quit-ask", yes=True)
    except (OSError, ValueError):
        pass  # The browser can exit before its reply is written.
    assert process.wait(timeout=12) == 0
    stream.close()
    return time.monotonic() - began


result = {"world": world, "bundleID": identity, "app": str(app), "evidence": str(evidence)}
try:
    start(1)
    # Authentication pages are deliberately excluded from the Library.
    # Browse an ordinary research page carrying a synthetic session cookie.
    url = base + "/research?" + world
    ask("link", url=url)
    tab = wait(lambda: next((t for t in ask("tabs")["tabs"] if t.get("url") == url), None))
    if args.loading:
        def current_document():
            state = ask("eval", id=tab["id"], js="({url: location.href, ready: document.readyState})").get("value")
            return state if isinstance(state, dict) and state.get("url") == url else None
        state = wait(current_document)
        result["documentBeforeQuit"] = state
        assert state["ready"] == "loading", result
    else:
        # A new WebView's about:blank is already complete. Check the actual
        # document URL too, rather than the tab's early logical address.
        wait(lambda: ask("eval", id=tab["id"],
                         js="({url: location.href, ready: document.readyState})").get("value")
             == {"url": url, "ready": "complete"})
        ask("eval", id=tab["id"], js="document.title='Quit fixture final title'; true")
    result["quitSeconds"] = quit_browser()
    history = folder / "history.json"
    rows = json.loads(history.read_text()) if history.exists() else []
    result["historyKept"] = any(row.get("url") == url for row in rows)
    diary = folder / "diary.sqlite"
    result["diaryKept"] = False
    if diary.exists():
        with sqlite3.connect(str(diary)) as connection:
            result["diaryKept"] = bool(connection.execute("SELECT COUNT(*) FROM pages WHERE url=?", (url,)).fetchone()[0])
    start(2)
    ask("link", url=base + "/echo?" + world)
    echo = wait(lambda: next((r for r in requests if r["path"] == "/echo?" + world), None))
    result["sessionKept"] = "session=synthetic-current" in echo["cookie"]
    result["persistentKept"] = "lasting=synthetic-rotated" in echo["cookie"]
    result["secondQuitSeconds"] = quit_browser()
    result["requests"] = requests
    result["passed"] = all(result[key] for key in ("historyKept", "diaryKept", "sessionKept", "persistentKept"))
    print(json.dumps(result, indent=2), flush=True)
    (evidence / "result.json").write_text(json.dumps(result, indent=2))
    if not result["passed"]:
        raise SystemExit(1)
finally:
    if process and process.poll() is None:
        process.kill()
        process.wait()
    if stream and not stream.closed:
        stream.close()
    server.shutdown()
    subprocess.run(["security", "delete-generic-password", "-s", service],
                   stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=10)
