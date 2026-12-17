#!/usr/bin/env python3
"""Run current-source native tests in exact, sequential, bounded shards.

Sharding and retained-result policy adapted from the earlier Opal (search-browser) Tests/run-ci-tests.py.
Copyright (c) 2026 Office Commun. MIT, see THIRD_PARTY_NOTICES.md.
"""
import argparse
import hashlib
import json
import os
import platform
from pathlib import Path
import re
import signal
import subprocess
import sys
import tempfile
import uuid
import xml.etree.ElementTree as ET

ROOT = Path(__file__).resolve().parents[1]
TARGETS = ("OpalTests", "MailCoreTests")
CASE_ID = re.compile(r"(OpalTests|MailCoreTests)\.([^/\s]+)/([^\r\n]+)")
HEAVY = {"LibraryChromeTests", "LibraryMotionTests", "SidebarPressTests", "PinDefaultDropTests",
         "PinDragTests", "TabCaptureTests", "PageFullScreenMoveTests", "SecureInputTests",
         "CompositionReturnTests", "InputMethodTests", "OmniboxInputMethodTests",
         "QuestionKeysTests", "LibraryKeysTests", "PageHandoffTests",
         "DownloadPrivacyTests", "PageCloseSafetyTests", "AgentPopupFocusTests", "LinkWindowHandoffTests",
         # Not heavy, but alone: it clears its test world's whole history, Archive and website data,
         # which every suite beside it in one process shares.
         "ClearAllTests",
         # Alone too: its extension is registered in the one list every suite
         # that loads an extension makes anew.
         "ExtensionExternalTests",
         # Alone: it opens a real menu, which starts AppKit's event thread. From then
         # on any event the Mac sends stops the test process's main loop, and Swift's
         # entry point exits, with the suites beside it unfinished.
         "SteadyMenuTests"}
INPUT_ROOTS = ("Sources", "Tests", "Resources", "OpalCore/Client", "scripts", "Skills", "skill", "Icon", "docs/privacy.md", "build.sh", "Package.swift", "Package.resolved")
# Suites that run only when asked: each skips itself unless its variable is
# set (`.enabled(if:)` on the suite). With the variable unset, every case of
# the suite skipped is opted out on purpose: recorded, never a pass, and no
# block. With it set, the suite must run and pass like any other.
OPT_IN = {"OpalTests.SyncLiveTests": "OPAL_SYNC_LIVE",
          # Writes to the login keychain of the Mac it runs on.
          "OpalTests.MailKeychainTests": "OPAL_LOGIN_KEYCHAIN"}

# Suites and single cases that may skip themselves because this repository or
# an ordinary run lacks what they need, and what that is. A skip named here is
# recorded with its reason, never a pass, and no block; any other skip blocks.
NAMED_SKIPS = {
    # Samples kept out of this repository: pages recorded from real calls, and
    # a stand-in for a program.
    "OpalTests.CallStageZoomTests": "pages saved from a Zoom call (evals/calls/zoom)",
    "OpalTests.CallStageSlackTests": "pages saved from a Slack huddle (evals/calls/slack)",
    "OpalTests.GeminiACPTests": "a stand-in for the agy program (evals/gemini-acp)",
    "OpalTests.FiltersTests/testRealListsCompile": "a folder of filter lists (SHIELD_LISTS)",
    # A test process with a running app of its own (scripts/runs/appkit_gate_tests.py).
    "OpalTests.ColumnHoverHostTests": "a running AppKit app and real pointer input",
    "OpalTests.PlayerClockViewTests": "a running AppKit app",
    "OpalTests.TuneWatchLifecycleTests": "a running AppKit app",
    "OpalTests.FloatTeardownLifetimeTests": "a fresh AppKit process of its own",
    "OpalTests.ClosedFloatPageLifetimeTests/returningVideoDropsItsMatchingStillButOtherLandingsKeepTheirs()":
        "a fresh AppKit process of its own",
    "OpalTests.OutsideAutofillTests": "a running AppKit app (scripts/tests/run-autofill-native.py)",
    "OpalTests.ApplePasswordsTests/aListedAppleLoginFillsOnlyItsAdmittedSite(shared:)":
        "a running AppKit app (scripts/tests/run-autofill-native.py)",
    # The signed helper app of the other engine.
    "OpalTests.ChromiumSleepTests": "the signed Chromium helper",
    # Set up by a script of their own, or run by hand for their numbers.
    "OpalTests.GeminiTerminalDiagnosticsTests/aHelperNeverReturnsAnEarlyAnswerAfterALateProcessFailure()":
        "OPAL_GEMINI_ONCE_FIXTURE",
    "OpalTests.GmailConnectionGateTests": "a made-up Google client in the environment",
    "OpalTests.LocalNetworkCostTests": "a run of its own, for its timings",
    "OpalTests.ManualUpdateTests/testManualCheckKeepsSavedChannel": "scripts/runs/manual_update_tests.py",
    "OpalTests.ShieldSourceLifecycleTests": "OPAL_CHECK_WORLD",
    "OpalTests.TransparencyCompositorTests/actualBrowserChromeBlursTheDesktopAndKeepsItsPageOpaque()":
        "screen capture (OPAL_TRANSPARENCY_CAPTURE)",
    "OpalTests.PasswordManagersTests/unlockPasswordKeychainRoundTrip()": "the login keychain (OPAL_LOGIN_KEYCHAIN)",
    "MailCoreTests.ICloudWireTests/iCloudsRealServersRefuseAMadeUpPasswordAsAPassword()": "Apple's servers (OPAL_MAIL_WIRE)",
    "MailCoreTests.MailStoreLagBench": "a run of its own, for its timings (OPAL_MAIL_BENCH)"}


def named_skip(case):
    """What a case that may skip itself needs, or None for one that must run."""
    return NAMED_SKIPS.get(case) or next((why for name, why in NAMED_SKIPS.items() if case.startswith(name + "/")), None)


def named_skips(observed):
    return [{"id": row["id"], "needs": named_skip(row["id"])} for row in observed
            if row["status"] == "skipped" and named_skip(row["id"])]


def opt_in_suite(case):
    return next((suite for suite in OPT_IN if case.startswith(suite + "/")), None)


def opted_out(cases, env):
    """The planned cases of opt-in suites whose variable this environment leaves unset."""
    return {case for case in cases if opt_in_suite(case) and OPT_IN[opt_in_suite(case)] not in env}


def parse_discovery(output):
    cases = []
    for line in output.splitlines():
        line = line.strip()
        if line.startswith(tuple(target + "." for target in TARGETS)):
            if not CASE_ID.fullmatch(line):
                raise ValueError("Unsupported discovered test identifier: " + line)
            cases.append(line)
        elif re.match(r"[A-Za-z_]\w*\.[^/\s]+/[^\s]+", line):
            raise ValueError("Unknown test target: " + line)
    if not cases or len(cases) != len(set(cases)):
        raise ValueError("Discovery is empty or contains duplicate identifiers")
    return cases


def plan_cases(cases, maximum=50):
    if maximum < 1 or not cases or len(cases) != len(set(cases)) or any(not CASE_ID.fullmatch(case) for case in cases):
        raise ValueError("Discovery contains no cases, duplicate or unsupported identifiers")
    groups = {}
    for case in sorted(cases):
        groups.setdefault((case.rsplit("/", 1)[0], case.endswith(")")), []).append(case)
    shards, pending = [], []
    for (name, modern), group in groups.items():
        if pending and pending[0].endswith(")") != modern:
            shards.append(pending)
            pending = []
        short = name.rsplit("/", 1)[-1].split(".")[-1]
        per_case = short == "DownloadLifecycleTests"
        if per_case or short in HEAVY or len(group) > maximum:
            if pending:
                shards.append(pending)
                pending = []
            shards.extend([[case] for case in group] if per_case else [group])
        else:
            if pending and len(pending) + len(group) > maximum:
                shards.append(pending)
                pending = []
            pending.extend(group)
    if pending:
        shards.append(pending)
    flattened = [case for shard in shards for case in shard]
    if len(flattened) != len(cases) or set(flattened) != set(cases):
        raise ValueError("Execution plan must cover discovery exactly once")
    return shards


def case_filter(cases):
    # Runtime Swift Testing IDs include a source location that discovery
    # omits. xUnit still must match the original IDs exactly once.
    suffix = r"(?:/[^\r\n]+:[0-9]+:[0-9]+)?"
    return "^(?:" + "|".join(re.escape(case) + (suffix if case.endswith(")") else "") for case in cases) + ")$"


def shard_command(cases, report):
    swift_testing = all(case.endswith(")") for case in cases)
    if not swift_testing and any(case.endswith(")") for case in cases):
        raise ValueError("Run the two native frameworks separately")
    command = ["swift", "test", "--skip-build", "--disable-xctest" if swift_testing else "--enable-xctest",
               "--enable-swift-testing" if swift_testing else "--disable-swift-testing", "--filter", case_filter(cases)]
    if swift_testing:
        command += ["--xunit-output", str(report)]
    return command


def native_environment(world, inherited=None):
    if not re.fullmatch(r"[a-z0-9][a-z0-9-]+", world) or world in ("1", "test"):
        raise ValueError("Use a fresh named native test world")
    env = dict(os.environ if inherited is None else inherited)
    env.update(OPAL_PROBE=world, OPAL_SWITCH_ISOLATE_WEBKIT="1", OPAL_ENGINE="webkit", OPAL_CEF="0")
    env.pop("OPAL_TEST_KEYCHAIN", None)
    return env


def require_full_inventory(cases):
    targets = {CASE_ID.fullmatch(case)[1] for case in cases}
    frameworks = {"swift-testing" if case.endswith(")") else "xctest" for case in cases}
    if targets != set(TARGETS) or frameworks != {"xctest", "swift-testing"}:
        raise ValueError("Complete discovery must include every known target and both native frameworks")


def result_counters(element):
    attributes = {"executed": "tests", "skipped": "skipped", "failures": "failures", "errors": "errors"}
    if any(attribute not in element.attrib for attribute in attributes.values()):
        raise ValueError("Native result summary is missing required counters")
    counts = {key: int(element.attrib[attribute]) for key, attribute in attributes.items()}
    if min(counts.values()) < 0:
        raise ValueError("Negative native result counter")
    return counts


def assess(cases, output, code, opt_outs=frozenset()):
    """Admit Swift Testing's xUnit. `opt_outs`: planned cases of opt-in suites
    whose variable was unset for the shard (`opted_out`)."""
    result = {"ok": False, "blocked": False, "exit_code": code, "planned": len(cases),
              "counts": None, "passed": 0, "observed_exactly_once": False, "cases": cases,
              "observed": [], "opted_out": []}
    try:
        root = ET.fromstring(output)
        if root.tag not in ("testsuites", "testsuite"):
            raise ValueError("Unsupported xUnit root")
        suites = [root] if root.tag == "testsuite" else list(root)
        if not suites or any(suite.tag != "testsuite" for suite in suites):
            raise ValueError("Missing native result suites")
        totals = dict.fromkeys(("executed", "skipped", "failures", "errors"), 0)
        for suite in suites:
            if any(child.tag not in ("testcase", "properties", "system-out", "system-err") for child in suite):
                raise ValueError("Unsupported native suite result child")
            numbers = result_counters(suite)
            rows = suite.findall("testcase")
            if len(suite.findall(".//testcase")) != len(rows):
                raise ValueError("Summary does not match all observed cases")
            skipped = failed = errors = 0
            for row in rows:
                module, separator, nested = row.get("classname", "").partition(".")
                # Discovery separates nested Swift suites with '/', while
                # the SDK's xUnit classname joins them with '.'.
                case = module + separator + nested.replace(".", "/") + "/" + row.get("name", "")
                if not CASE_ID.fullmatch(case):
                    raise ValueError("Unsupported observed case: " + case)
                allowed = {"skipped", "failure", "error", "system-out", "system-err", "properties"}
                if any(child.tag not in allowed for child in row):
                    raise ValueError("Unsupported native terminal result child")
                statuses = [child.tag for child in row if child.tag in ("skipped", "failure", "error")]
                # A case that failed in several places has an entry for each.
                if len(set(statuses)) > 1 or statuses.count("skipped") > 1 or any(len(child) for child in row if child.tag in ("skipped", "failure", "error")):
                    raise ValueError("Malformed native terminal status")
                if any(row.findall(".//" + tag) != row.findall(tag) for tag in ("testcase", "skipped", "failure", "error")):
                    raise ValueError("Hidden native terminal status")
                is_skip, is_fail, is_error = (tag in statuses for tag in ("skipped", "failure", "error"))
                skipped += is_skip
                failed += statuses.count("failure")
                errors += statuses.count("error")
                status = "failed" if is_fail or is_error else "skipped" if is_skip else "passed"
                result["observed"].append({"id": case, "status": status})
            for tag in ("skipped", "failure", "error"):
                if suite.findall(".//" + tag) != [status for row in rows for status in row.findall(tag)]:
                    raise ValueError("Terminal status outside an observed testcase")
            # The SDK's `tests` counts the cases that ran; a skipped case is
            # listed, and counted only in `skipped`.
            if numbers["executed"] != len(rows) - skipped:
                raise ValueError("Summary does not match all observed cases")
            if (numbers["skipped"], numbers["failures"], numbers["errors"]) != (skipped, failed, errors):
                raise ValueError("Terminal statuses do not match summary counts")
            for key in totals:
                totals[key] += numbers[key]
        if root.tag == "testsuites" and any(key in root.attrib for key in ("tests", "skipped", "failures", "errors")):
            if result_counters(root) != totals:
                raise ValueError("Root result counters do not match the observed suites")
        result["counts"] = totals
        seen = [row["id"] for row in result["observed"]]
        exact = len(seen) == len(set(seen)) == len(cases) and set(seen) == set(cases)
        result["observed_exactly_once"] = exact
        result["passed"] = sum(row["status"] == "passed" for row in result["observed"])
        # Skipped on purpose: an opt-in suite left unasked, every case of it
        # here skipped. Any other skip, or one of a suite that half ran, blocks.
        statuses = {}
        for row in result["observed"]:
            statuses.setdefault(opt_in_suite(row["id"]), []).append(row["status"])
        result["opted_out"] = [row["id"] for row in result["observed"]
                               if row["status"] == "skipped" and row["id"] in opt_outs
                               and all(status == "skipped" for status in statuses[opt_in_suite(row["id"])])]
        admitted = code == 0 and exact and not totals["failures"] and not totals["errors"]
        result["named_skips"] = named_skips(result["observed"])
        result["blocked"] = admitted and totals["skipped"] > len(result["opted_out"]) + len(result["named_skips"])
        result["ok"] = admitted and not result["blocked"]
    except (ET.ParseError, ValueError) as error:
        result["admission_error"] = str(error)
    return result


def assess_xctest(cases, output, code):
    """Admit Apple's sequential case events and bundle counts, including skips.

    SwiftPM's sequential XCTest path emits no XML. Its parallel XML drops
    skipped-test accounting, so it cannot be used as qualification evidence.
    """
    result = {"ok": False, "blocked": False, "exit_code": code, "planned": len(cases),
              "counts": None, "passed": 0, "observed_exactly_once": False, "cases": cases, "observed": []}
    duration = r"[0-9]+(?:\.[0-9]+)?"
    event = re.compile(r"Test Case '-\[([^\s\]]+) ([^\s\]]+)\]' (?:started\.|(passed|failed|skipped) \(" + duration + r" seconds\)\.)")
    suite = re.compile(r"Test Suite '([^']+)' (started|passed|failed) at \d{4}-\d\d-\d\d \d\d:\d\d:\d\d(?:\.\d+)?\.")
    count = re.compile(r"\s*Executed (\d+) tests?, with (?:(\d+) tests? skipped and )?(\d+) failures? \((\d+) unexpected\) in "
                       + duration + r" \(" + duration + r"\) seconds")
    records = iter(line for line in output.splitlines() if line.startswith(("Test Case ", "Test Suite "))
                   or line.lstrip().startswith("Executed "))
    stack, bundles, starts = [], {}, set()
    active_case = None
    target = None
    try:
        for line in records:
            found = event.fullmatch(line)
            if found:
                case = found[1] + "/" + found[2]
                if target is None or not stack or not CASE_ID.fullmatch(case) or not case.startswith(target + "."):
                    raise ValueError("XCTest case outside its target bundle")
                if found[3] is None:
                    if active_case is not None or case in starts:
                        raise ValueError("Duplicate or overlapping XCTest start")
                    active_case = case
                    starts.add(case)
                else:
                    if active_case != case:
                        raise ValueError("Unpaired XCTest terminal event")
                    active_case = None
                    result["observed"].append({"id": case, "status": found[3]})
                continue

            boundary = suite.fullmatch(line)
            if not boundary or active_case is not None:
                raise ValueError("Unexpected or incomplete XCTest record")
            name, status = boundary.groups()
            if status == "started":
                if not stack:
                    if name != "Selected tests":
                        raise ValueError("Missing enclosing Selected tests suite")
                    target = None
                elif len(stack) == 1:
                    if name not in {item + ".xctest" for item in TARGETS} or target is not None:
                        raise ValueError("Expected one XCTest bundle in each Selected tests run")
                    target = name[:-7]
                    if target in bundles:
                        raise ValueError("Duplicate XCTest bundle")
                elif name == "Selected tests" or name.endswith(".xctest"):
                    raise ValueError("Unexpected nested XCTest bundle")
                stack.append((name, len(result["observed"]), []))
                continue

            if not stack or stack[-1][0] != name:
                raise ValueError("Unpaired XCTest suite termination")
            _, first_case, children = stack.pop()
            summary = count.fullmatch(next(records, ""))
            if not summary:
                raise ValueError("Missing or malformed XCTest suite counters")
            numbers = {"executed": int(summary[1]), "skipped": int(summary[2] or 0),
                       "failures": int(summary[3]), "errors": int(summary[4])}
            rows = result["observed"][first_case:]
            if (numbers["executed"] != len(rows) or numbers["skipped"] != sum(row["status"] == "skipped" for row in rows)
                    or numbers["failures"] < sum(row["status"] == "failed" for row in rows)
                    or numbers["errors"] > numbers["failures"] or (status == "failed") != bool(numbers["failures"])):
                raise ValueError("XCTest suite status or counters contradict case outcomes")
            if any(numbers[key] < sum(child[key] for child in children) for key in ("failures", "errors")):
                raise ValueError("XCTest suite dropped failures from its children")
            if stack:
                stack[-1][2].append(numbers)
                if len(stack) == 1:
                    bundles[target] = numbers
            elif children != [numbers]:
                raise ValueError("Selected tests summary differs from its target bundle")

        expected_targets = {CASE_ID.fullmatch(case)[1] for case in cases}
        if stack or active_case is not None or not expected_targets <= bundles.keys():
            raise ValueError("Incomplete XCTest suite or missing target bundle")
        totals = {key: sum(bundle[key] for bundle in bundles.values()) for key in ("executed", "skipped", "failures", "errors")}
        seen = [row["id"] for row in result["observed"]]
        exact = bool(cases) and len(starts) == len(seen) == len(cases) and starts == set(seen) == set(cases)
        result.update(counts=totals, passed=sum(row["status"] == "passed" for row in result["observed"]), observed_exactly_once=exact)
        admitted = code == 0 and exact and not totals["failures"]
        result["named_skips"] = named_skips(result["observed"])
        result["blocked"] = admitted and totals["skipped"] > len(result["named_skips"])
        result["ok"] = admitted and not result["blocked"]
    except ValueError as error:
        result["admission_error"] = str(error)
    return result


def new_log_folder(results):
    results.parent.mkdir(parents=True, exist_ok=True)
    return Path(tempfile.mkdtemp(prefix=results.stem + "-", dir=results.parent))


def source_identity(root=ROOT):
    tracked = subprocess.check_output(["git", "ls-files", "-z", "--cached"], cwd=root).split(b"\0")
    pending = subprocess.check_output(["git", "ls-files", "-z", "--others", "--exclude-standard", "--", *INPUT_ROOTS], cwd=root).split(b"\0")
    files = tracked + pending
    digest = hashlib.sha256()
    for entry in sorted(set(files)):
        if not entry:
            continue
        name = os.fsdecode(entry)
        path = root / name
        if name.startswith("docs/superpowers/") or name == "docs/TESTING.md" or path.suffix.lower() == ".pyc" or not path.is_file():
            continue
        digest.update(entry + b"\0" + hashlib.sha256(path.read_bytes()).digest())
    return digest.hexdigest()


def stop_process_group(process, grace=0.3):
    # Keep signaling this invocation's group even after its leader exits.
    # A child can ignore TERM while swift exits promptly.
    def signal_group(number):
        try:
            os.killpg(process.pid, number)
            return True
        except ProcessLookupError:
            return False
        except PermissionError:
            if number == 0:
                return True  # Restricted signal queries are not proof of exit.
            raise
    if signal_group(signal.SIGTERM):
        import time
        until = time.monotonic() + grace
        while time.monotonic() < until:
            process.poll()  # Reap an exited leader without forgetting its group.
            if not signal_group(0):
                break
            time.sleep(0.02)
        process.poll()
        signal_group(signal.SIGKILL)
    process.wait()


def run_process(command, cwd, env, log, timeout):
    previous = signal.getsignal(signal.SIGTERM)
    def terminated(number, frame):
        raise KeyboardInterrupt
    signal.signal(signal.SIGTERM, terminated)
    try:
        return run_process_owned(command, cwd, env, log, timeout)
    finally:
        signal.signal(signal.SIGTERM, previous)


def run_process_owned(command, cwd, env, log, timeout):
    with log.open("w") as stream:
        try:
            process = subprocess.Popen(command, cwd=cwd, env=env, stdout=stream, stderr=subprocess.STDOUT, start_new_session=True)
        except OSError as error:
            stream.write(str(error) + "\n")
            return {"exit_code": 127, "timed_out": False, "interrupted": False, "command": command}
        try:
            return {"exit_code": process.wait(timeout=timeout), "timed_out": False, "interrupted": False, "command": command}
        except (subprocess.TimeoutExpired, KeyboardInterrupt) as error:
            interrupted = isinstance(error, KeyboardInterrupt)
            stop_process_group(process)
            stream.write("\nNative shard interrupted or timed out; detached-fixture cleanup is unqualified.\n")
            return {"exit_code": 130 if interrupted else 124, "timed_out": not interrupted,
                    "interrupted": interrupted, "command": command}


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--filter", help="Focused discovery-ID regular expression; omitted means complete suite")
    parser.add_argument("--results", type=Path, default=ROOT / "build/ci-swift/results.json")
    parser.add_argument("--jobs", type=int, default=4)
    parser.add_argument("--maximum", type=int, default=50)
    parser.add_argument("--timeout", type=float, default=300, help="Seconds per test shard")
    parser.add_argument("--discovery-timeout", type=float, default=1800)
    parser.add_argument("--disposable-desktop", action="store_true", help="This Mac user/VM is disposable, without owner accounts or clipboard")
    args = parser.parse_args(argv)
    if min(args.jobs, args.maximum, args.timeout, args.discovery_timeout) <= 0:
        parser.error("Jobs, shard size and deadlines must be positive")
    hosted = os.environ.get("GITHUB_ACTIONS") == "true" and os.environ.get("RUNNER_ENVIRONMENT") == "github-hosted"
    if args.filter is None and not (hosted or args.disposable_desktop):
        parser.error("Full native runs require a disposable desktop (AGENTS.md isolation policy). Use --filter for an assessed focused run.")
    try:
        selected_filter = re.compile(args.filter) if args.filter is not None else None
    except re.error as error:
        parser.error(str(error))
    results = args.results.resolve()
    logs = new_log_folder(results)
    run_id = uuid.uuid4().hex[:12]
    record = {"ok": False, "mode": "focused" if selected_filter else "full", "commit": subprocess.check_output(["git", "rev-parse", "HEAD"], cwd=ROOT, text=True).strip(),
              "platform": platform.platform(), "architecture": platform.machine(),
              "source_identity": source_identity(), "runner_sha256": hashlib.sha256(Path(__file__).read_bytes()).hexdigest(),
              "run_directory": str(logs), "disposable_desktop": hosted or args.disposable_desktop,
              "policy": "current-source discovery, sequential class shards, no retries", "shards": []}

    def save():
        encoded = json.dumps(record, indent=2) + "\n"
        (logs / "results.json").write_text(encoded)
        # Replace the latest pointer atomically, retaining the unique snapshot.
        temporary = logs / "latest.json"
        temporary.write_text(encoded)
        os.replace(temporary, results)

    save()
    discovery_log = logs / "discovery.log"
    world = "opal-ci-discovery-" + run_id
    discovery = run_process(["swift", "test", "-j", str(args.jobs), "--enable-xctest", "--enable-swift-testing", "list"], ROOT, native_environment(world), discovery_log, args.discovery_timeout)
    discovery["world"] = world
    discovery["log"] = str(discovery_log)
    record["discovery"] = discovery
    save()
    try:
        if discovery["exit_code"] != 0:
            raise ValueError("Native discovery failed; preserve its build/discovery log")
        cases = parse_discovery(discovery_log.read_text(errors="replace"))
        selected = [case for case in cases if selected_filter is None or selected_filter.search(case)]
        shards = plan_cases(selected, args.maximum)
        if len(selected) == len(cases):
            require_full_inventory(cases)
            record["mode"] = "full"
            if not record["disposable_desktop"]:
                raise ValueError("The filter selects the complete suite; a disposable desktop is required")
        selected_ids = set(selected)
        record.update(discovered=len(cases), selected=len(selected), omitted=[case for case in cases if case not in selected_ids])
        if source_identity() != record["source_identity"]:
            raise ValueError("Source changed during discovery; freeze and rebuild the candidate")
        save()
        for index, shard in enumerate(shards):
            label = f"shard-{index:03d}"
            log, report = logs / (label + ".log"), logs / (label + ".xml")
            world = "opal-ci-" + run_id + "-" + str(index)
            command = shard_command(shard, report)
            env = native_environment(world)
            ran = run_process(command, ROOT, env, log, args.timeout)
            modern = shard[0].endswith(")")
            checked = (assess(shard, report.read_text(errors="replace") if report.exists() else "", ran["exit_code"], opted_out(shard, env))
                       if modern else assess_xctest(shard, log.read_text(errors="replace"), ran["exit_code"]))
            checked.setdefault("opted_out", [])
            checked.update(log=str(log), xml=str(report) if modern else None,
                           format="swift-testing-xunit" if modern else "xctest-events", world=world, **ran)
            record["shards"].append(checked)
            save()
            if ran.get("interrupted"):
                raise ValueError("Native run interrupted; no further shards launched")
            mark = "PASS" if checked["ok"] else "BLOCKED" if checked["blocked"] else "FAIL"
            aside = f", {len(checked['opted_out'])} opted out" if checked["opted_out"] else ""
            print(f"{mark} {label}: {checked['passed']}/{len(shard)} passed{aside}; {log}", flush=True)
        planned = [case for shard in record["shards"] for case in shard["cases"]]
        record["planned_exactly_once"] = len(planned) == len(set(planned)) == len(selected) and set(planned) == set(selected)
        record["source_unchanged"] = source_identity() == record["source_identity"]
        record["passed"] = sum(shard["passed"] for shard in record["shards"])
        record["skipped"] = sum((shard["counts"] or {}).get("skipped", 0) for shard in record["shards"])
        record["opted_out"] = [{"id": case, "needs": OPT_IN[opt_in_suite(case)]}
                               for shard in record["shards"] for case in shard["opted_out"]]
        record["named_skips"] = [row for shard in record["shards"] for row in shard.get("named_skips", [])]
        record["ok"] = record["planned_exactly_once"] and record["source_unchanged"] and all(shard["ok"] for shard in record["shards"])
        record["blocked"] = (record["planned_exactly_once"] and record["source_unchanged"]
                             and all(shard["ok"] or shard["blocked"] for shard in record["shards"])
                             and any(shard["blocked"] for shard in record["shards"]))
        record["full_suite_passed"] = record["mode"] == "full" and record["ok"]
    except ValueError as error:
        record["error"] = str(error)
        print("FAIL: " + str(error), file=sys.stderr)
    save()
    unasked = sorted({row["needs"] for row in record.get("opted_out", [])})
    aside = f" ({len(record['opted_out'])} opted out, unset: {', '.join(unasked)})" if unasked else ""
    print(f"Native {record['mode']}: {record.get('passed', 0)} passed, {record.get('skipped', 0)} skipped{aside}; {results}", flush=True)
    return 0 if record["ok"] else 2 if record.get("blocked") else 1


if __name__ == "__main__":
    sys.exit(main())
