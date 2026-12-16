#!/usr/bin/env python3
"""Exercise Organize Tabs in an owned, signed fixture copy, without model calls.

Usage: run.py /absolute/OpalFixture.app /absolute/evidence-folder
The app must use CFBundleIdentifier app.opal.tidyfixture.dev. Each light
and dark run owns fresh preferences, data and WebKit stores. Existing bench
verbs create ordinary user tabs and inject a synthetic grouping answer.
Screenshots use the app's own window printing, not desktop screen capture.
"""
import argparse
import html
import http.server
import json
import os
from pathlib import Path
import plistlib
import socket
import subprocess
import threading
import time
import traceback
import uuid


TOPICS = {
    "Kyoto Trip": ("kyoto", ["Kyoto autumn itinerary", "Kyoto train passes", "Kyoto temples", "Kyoto hotels"]),
    "Sourdough Baking": ("bread", ["Sourdough starter care", "Sourdough hydration", "Sourdough oven timing", "Sourdough shaping"]),
    "Swift Concurrency": ("swift", ["Swift actor isolation", "Swift task cancellation", "Swift async sequences", "Swift structured concurrency"]),
}
CONTROLS = {
    "/control/pinned": "Pinned reference",
    "/control/kept": "Kept reference",
    "/control/folder-a": "Existing folder A",
    "/control/folder-b": "Existing folder B",
}


def row_shape(tabs):
    """Order, tab identity and folder/pin/kept structure, without load timing."""
    fields = ("id", "url", "row", "pinned", "kept", "folder", "folderPath", "folderToday")
    return [{key: tab.get(key) for key in fields} for tab in tabs]


class Run:
    def __init__(self, app, info, evidence, theme):
        self.world = "tidy-" + theme + "-" + uuid.uuid4().hex[:10]
        self.folder = Path.home() / "Library/Application Support" / ("Opal (" + self.world + ")")
        self.evidence = evidence / self.world
        self.evidence.mkdir(parents=True)
        self.app, self.info, self.theme = app, info, theme
        self.process = self.stream = None
        self.result = dict(world=self.world, bundleID=info["CFBundleIdentifier"],
                           app=str(app), theme=theme, evidence=str(self.evidence), passed=False)
        self.events = (self.evidence / "bench-requests.jsonl").open("w")

    def ask(self, command, **arguments):
        request = dict(do=command, **arguments)
        began = time.monotonic()
        record = dict(request=request, at=time.time())
        try:
            with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as client:
                client.settimeout(15)
                # Never fall back to an owner app's standard bench socket.
                client.connect(str(self.folder / "bench.sock"))
                client.sendall((json.dumps(request) + "\n").encode())
                output = b""
                while b"\n" not in output:
                    chunk = client.recv(65536)
                    if not chunk:
                        break
                    output += chunk
                    if len(output) > 4_000_000:
                        raise ValueError("Oversized fixture reply")
            reply = json.loads(output.split(b"\n")[0])
            record["reply"] = reply
            assert "error" not in reply, reply
            return reply
        except Exception as error:
            record["error"] = repr(error)
            raise
        finally:
            record["seconds"] = time.monotonic() - began
            self.events.write(json.dumps(record) + "\n")
            self.events.flush()

    def wait(self, predicate, seconds=35):
        deadline, last = time.monotonic() + seconds, None
        while time.monotonic() < deadline:
            if self.process.poll() is not None:
                raise AssertionError("Owned fixture exited: " + str(self.process.returncode))
            try:
                value = predicate()
                if value:
                    return value
            except (OSError, ValueError) as error:
                last = repr(error)
            time.sleep(0.05)
        raise AssertionError("Fixture condition timed out: " + str(last))

    def tabs(self):
        return self.ask("tabs")["tabs"]

    def snapshot(self, name):
        state = dict(tabs=self.tabs(), research=self.ask("research", wait=0),
                     kept=self.ask("kept"), notice=self.ask("teach", action="state", wait=0))
        (self.evidence / (name + ".json")).write_text(json.dumps(state, indent=2))
        return state

    def shot(self, name):
        path = self.evidence / (name + ".png")
        try:
            self.ask("winshot", browserWindow=1, native=True, path=str(path))
        except AssertionError:
            self.ask("winshot", browserWindow=1, print=True, path=str(path))
        assert path.read_bytes().startswith(b"\x89PNG\r\n\x1a\n"), path

    def start(self):
        suite = "app.opal.browser.test." + self.world
        for key, value in [("bench", True), ("welcomed", True), ("quit.warn", False),
                           ("links.small", False), ("tidy.tabs", True), ("tidy.titles", False),
                           ("folders.names", False), ("tabs.linkFolders", False),
                           ("tidy.downloads", False), ("search.suggest", False)]:
            subprocess.run(["defaults", "write", suite, key, "-bool", str(value).lower()], check=True, timeout=15)
        subprocess.run(["defaults", "write", suite, "look", "-string", self.theme], check=True, timeout=15)
        env = dict(os.environ, OPAL_PROBE=self.world,
                   OPAL_SWITCH_ISOLATE_WEBKIT="1", OPAL_ENGINE="webkit", OPAL_HEADLESS="1",
                   OPAL_TIDY_ANSWER='{"groups":[]}')
        env.pop("OPAL_TEST_KEYCHAIN", None)
        executable = self.app / "Contents/MacOS" / self.info["CFBundleExecutable"]
        assert executable.resolve().is_relative_to(self.app), executable
        self.stream = (self.evidence / "app.log").open("w")
        self.process = subprocess.Popen([str(executable)], env=env, stdout=self.stream, stderr=subprocess.STDOUT)
        self.wait(lambda: self.ask("tabs"), 60)
        self.ask("ui", sidebar=True)
        self.ask("resize", width=1100.0, height=850.0)
        self.ask("tidy-settings", titles=False, folders=False, downloads=False)
        look = self.ask("look")
        assert look["ownDark"] == (self.theme == "dark"), look
        self.result["appearance"] = look

    def open_page(self, url):
        self.ask("research", verb="go", url=url, wait=0)
        tab = self.wait(lambda: next((tab for tab in self.tabs() if tab.get("url") == url), None))
        assert not tab["bench"] and not tab["shy"], tab
        self.wait(lambda: self.ask("eval", id=tab["id"],
                                  js="({url:location.href,ready:document.readyState})").get("value")
                  == dict(url=url, ready="complete"))
        return tab

    def exercise(self, base):
        controls = {path: self.open_page(base + path) for path in CONTROLS}
        self.ask("kept", action="pin", ids=[controls["/control/pinned"]["id"]])
        self.ask("kept", action="keep", ids=[controls["/control/kept"]["id"]])
        self.ask("kept", action="folder", today=True, name="Already Filed",
                 ids=[controls[path]["id"] for path in ("/control/folder-a", "/control/folder-b")])
        # Interleave topics so grouping visibly changes row order.
        for index in range(4):
            for slug, _ in TOPICS.values():
                self.open_page(base + "/" + slug + "/" + str(index))
        before = self.snapshot("before")
        self.shot("before")
        eligible = [tab for tab in before["tabs"] if not any(
            [tab["bench"], tab["shy"], tab["pinned"], tab["kept"], bool(tab["folder"])])]
        assert len(eligible) == 12, eligible
        assert all(tab["url"].startswith(base + "/") for tab in eligible)
        control_ids = {tab["id"] for tab in controls.values()}
        controls_before = row_shape([tab for tab in before["tabs"] if tab["id"] in control_ids])
        groups = [dict(name=name, tabs=[index for index, tab in enumerate(eligible)
                                       if tab["url"].startswith(base + "/" + slug + "/")])
                  for name, (slug, _) in TOPICS.items()]
        assert all(len(group["tabs"]) == 4 for group in groups), groups
        self.result["injectedAnswer"] = dict(groups=groups)
        self.ask("research", verb="tidytabs", answer=json.dumps(dict(groups=groups)), wait=0)
        self.wait(lambda: not self.ask("research", wait=0)["tidy"]["tidying"])
        after = self.snapshot("after")
        assert len(after["tabs"]) == len(before["tabs"])
        assert row_shape([tab for tab in after["tabs"] if tab["id"] in control_ids]) == controls_before
        by_id = {tab["id"]: tab for tab in after["tabs"]}
        for group in groups:
            expected = {eligible[index]["id"] for index in group["tabs"]}
            actual = {tab["id"] for tab in after["tabs"] if tab["folder"] == group["name"]}
            assert actual == expected, (group["name"], actual, expected)
            assert all(by_id[identity]["folderToday"] for identity in expected)
        toast = after["notice"]["toast"]
        assert toast.get("words") == "Organized 12 tabs into 3 groups", toast
        # act names non-Undo actions; actual Undo is verified by restoring the row below.
        assert toast.get("act") in (None, ""), toast
        time.sleep(1.0)  # Let the production folder transition finish before capturing.
        self.shot("after")
        # Invoke the notice's actual Undo, the same action as its button.
        self.ask("teach", action="act", wait=0)
        undone = self.snapshot("undo")
        assert row_shape(undone["tabs"]) == row_shape(before["tabs"]), "Undo must restore exact row order and structure"
        before_folders = sorted((folder["key"], folder["name"], folder["tabs"]) for folder in before["kept"]["folders"])
        undo_folders = sorted((folder["key"], folder["name"], folder["tabs"]) for folder in undone["kept"]["folders"])
        assert before_folders == undo_folders, (before_folders, undo_folders)
        time.sleep(1.0)
        self.shot("undo")
        # A valid partial plan must report the remaining tabs and remain undoable.
        partial = [dict(name=groups[0]["name"], tabs=groups[0]["tabs"][:2])]
        self.ask("research", verb="tidytabs", answer=json.dumps(dict(groups=partial)), wait=0)
        self.wait(lambda: not self.ask("research", wait=0)["tidy"]["tidying"])
        partly = self.snapshot("partial")
        partial_toast = partly["notice"]["toast"]
        assert partial_toast.get("words") == "2 tabs in 1 group. 10 left loose.", partial_toast
        assert len([tab for tab in partly["tabs"] if tab["folder"] == partial[0]["name"]]) == 2
        assert row_shape([tab for tab in partly["tabs"] if tab["id"] in control_ids]) == controls_before
        time.sleep(1.0)
        self.shot("partial")
        self.ask("teach", action="act", wait=0)
        assert row_shape(self.tabs()) == row_shape(before["tabs"])
        self.result.update(partialNotice=partial_toast, partialExactRowUndo=True)
        # A folder of today's can take tabs, even one: a Kyoto tab joins
        # Already Filed after its last tab, the other three make a folder.
        kyoto = groups[0]["tabs"]
        join = [dict(name="Already Filed", tabs=kyoto[:1]), dict(name=groups[0]["name"], tabs=kyoto[1:])]
        self.ask("research", verb="tidytabs", answer=json.dumps(dict(groups=join)), wait=0)
        self.wait(lambda: not self.ask("research", wait=0)["tidy"]["tidying"])
        joined = self.snapshot("join")
        join_toast = joined["notice"]["toast"]
        assert join_toast.get("words") == "4 tabs in 2 groups. 8 left loose.", join_toast
        ids = [tab["id"] for tab in joined["tabs"]]
        filed = [tab for tab in joined["tabs"] if tab["folder"] == "Already Filed"]
        joiner = eligible[kyoto[0]]["id"]
        assert joiner in {tab["id"] for tab in filed} and len(filed) == 3, filed
        assert all(tab["folderToday"] and not tab["kept"] for tab in filed), filed
        anchors = [ids.index(controls[path]["id"]) for path in ("/control/folder-a", "/control/folder-b")]
        assert ids.index(joiner) == max(anchors) + 1, (ids.index(joiner), anchors)
        assert len([tab for tab in joined["tabs"] if tab["folder"] == groups[0]["name"]]) == 3
        time.sleep(1.0)
        self.shot("join")
        self.ask("teach", action="act", wait=0)
        assert row_shape(self.tabs()) == row_shape(before["tabs"]), "Undo must take the joined tab back out"
        self.result.update(joinNotice=join_toast, joinExactRowUndo=True)
        self.result.update(groupCounts={group["name"]: len(group["tabs"]) for group in groups},
                           excludedControls=controls_before, notice=toast, exactRowUndo=True)

    def close(self):
        if self.process and self.process.poll() is None:
            try:
                self.ask("quit-ask", yes=True)
            except (OSError, ValueError, AssertionError):
                pass  # Clean quit may close the socket before sending a reply.
            try:
                code = self.process.wait(timeout=12)
                self.result["exitCode"] = code
                assert code == 0, code
            except subprocess.TimeoutExpired:
                self.result["cleanExit"] = False
                self.process.terminate()
                try:
                    self.process.wait(timeout=5)
                except subprocess.TimeoutExpired:
                    self.process.kill()
                    self.process.wait(timeout=5)
                raise AssertionError("Owned fixture did not quit cleanly")
            self.result["cleanExit"] = True
        if self.stream:
            self.stream.close()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("app", type=Path)
    parser.add_argument("evidence", type=Path)
    args = parser.parse_args()
    app, evidence = args.app.resolve(), args.evidence.resolve()
    info = plistlib.loads((app / "Contents/Info.plist").read_bytes())
    assert info["CFBundleIdentifier"] == "app.opal.tidyfixture.dev", "Use an owned tidy fixture app copy"
    evidence.mkdir(parents=True, exist_ok=True)
    pages = dict(CONTROLS)
    for slug, titles in TOPICS.values():
        pages.update({"/" + slug + "/" + str(index): title for index, title in enumerate(titles)})
    requests = []

    class Page(http.server.BaseHTTPRequestHandler):
        def do_GET(self):
            requests.append(dict(path=self.path, at=time.time()))
            title = pages.get(self.path, "Local fixture asset")
            data = ("<!doctype html><meta charset=utf-8><title>" + html.escape(title)
                    + "</title><h1>" + html.escape(title) + "</h1><p>Local synthetic tab organization fixture.</p>").encode()
            self.send_response(200)
            self.send_header("Content-Type", "text/html; charset=utf-8")
            self.send_header("Content-Length", str(len(data)))
            self.end_headers()
            try:
                self.wfile.write(data)
            except (BrokenPipeError, ConnectionResetError):
                pass

        def log_message(self, *_):
            pass

    server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Page)
    threading.Thread(target=server.serve_forever, daemon=True).start()
    results = []
    try:
        for theme in ("light", "dark"):
            run = Run(app, info, evidence, theme)
            try:
                run.start()
                run.exercise("http://127.0.0.1:" + str(server.server_port))
                run.close()
                run.result["passed"] = True
            except Exception:
                run.result["error"] = traceback.format_exc()
                try:
                    run.close()
                except Exception:
                    run.result["cleanupError"] = traceback.format_exc()
            finally:
                run.events.close()
                (run.evidence / "result.json").write_text(json.dumps(run.result, indent=2))
                results.append(run.result)
    finally:
        server.shutdown()
        server.server_close()
        (evidence / "http-requests.json").write_text(json.dumps(requests, indent=2))
        (evidence / "results.json").write_text(json.dumps(results, indent=2))
    print(json.dumps([{key: result.get(key) for key in ["world", "theme", "passed", "cleanExit", "error"]} for result in results], indent=2))
    return 0 if len(results) == 2 and all(result["passed"] for result in results) else 1


if __name__ == "__main__":
    raise SystemExit(main())
