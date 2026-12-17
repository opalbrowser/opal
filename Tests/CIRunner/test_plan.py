"""Native runner admission tests. These do not launch an app or Swift build.

Adapted from the earlier Opal (search-browser) Tests/CIRunner/test_plan.py, MIT, Office Commun 2026.
"""
import importlib.util
import os
from pathlib import Path
import re
import subprocess
import sys
import tempfile
import unittest
from unittest import mock
from contextlib import redirect_stderr, redirect_stdout
import io

spec = importlib.util.spec_from_file_location("ci_runner", Path(__file__).parents[1] / "run-ci-tests.py")
runner = importlib.util.module_from_spec(spec)
spec.loader.exec_module(runner)
mail_spec = importlib.util.spec_from_file_location("mail_development", Path(__file__).with_name("check_mail_development.py"))
mail_development = importlib.util.module_from_spec(mail_spec)
mail_spec.loader.exec_module(mail_development)


def cases(name, count, target="OpalTests", swift_testing=False):
    suffix = "()" if swift_testing else ""
    return [f"{target}.{name}/testCase{index}{suffix}" for index in range(count)]


def xml(rows, tests=None, skipped=0, failures=0, errors=0):
    # As the SDK writes it: `tests` counts the cases that ran, a skipped one
    # only in `skipped`.
    content = "".join(f'<testcase classname="{name.rsplit("/", 1)[0].replace("/", ".")}" name="{name.rsplit("/", 1)[1]}">{status}</testcase>'
                      for name, status in rows)
    ran = sum("<skipped" not in status for _, status in rows)
    return ('<testsuites><testsuite name="empty-framework" tests="0" skipped="0" failures="0" errors="0"/>'
            f'<testsuite name="TestResults" tests="{ran if tests is None else tests}" '
            f'skipped="{skipped}" failures="{failures}" errors="{errors}">{content}</testsuite></testsuites>')


LIVE = "OpalTests.SyncLiveTests/twoMacsOverTheWeb()"
SKIPPED = "<skipped/>"


class PlanningTests(unittest.TestCase):
    def test_mixed_frameworks_and_targets_cover_each_case_once(self):
        discovered = (cases("Alpha", 28) + cases("Beta", 27, swift_testing=True)
                      + ["OpalTests.ReadyTests/prepares(cookiesFirst:)"] + cases("SQLiteTests", 3, "MailCoreTests"))
        shards = runner.plan_cases(discovered)
        self.assertEqual(sorted(case for shard in shards for case in shard), sorted(discovered))
        for case in discovered:
            self.assertEqual(sum(bool(re.fullmatch(runner.case_filter(shard), case)) for shard in shards), 1)
        for name in ("Alpha", "Beta", "ReadyTests", "SQLiteTests"):
            self.assertEqual(sum(any(f".{name}/" in case for case in shard) for shard in shards), 1)
        self.assertFalse(re.fullmatch(runner.case_filter(shards[0]), shards[0][0] + "Extra"))

    def test_runner_has_no_hard_coded_earlier_opal_download_count(self):
        self.assertEqual(len(runner.plan_cases(cases("Alpha", 1))), 1)
        for count in (1, 3, 7, 8):
            shards = runner.plan_cases(cases("Alpha", 1) + cases("DownloadLifecycleTests", count, swift_testing=True))
            self.assertTrue(all(len(shard) == 1 for shard in shards if "DownloadLifecycleTests/" in shard[0]))

    def test_runtime_source_location_and_frameworks_are_explicit(self):
        modern = "OpalTests.ReadyTests/prepares(cookiesFirst:)"
        expression = runner.case_filter([modern])
        self.assertIsNotNone(re.fullmatch(expression, modern + "/OpalTests/ReadyTests.swift:12:5"))
        self.assertIsNone(re.fullmatch(expression, modern + "Extra/OpalTests/ReadyTests.swift:12:5"))
        self.assertIn("--disable-xctest", runner.shard_command([modern], Path("result.xml")))
        self.assertNotIn("--xunit-output", runner.shard_command(cases("Legacy", 1), Path("unused.xml")))
        self.assertEqual(len(runner.plan_cases(cases("Both", 1) + cases("Both", 1, swift_testing=True))), 2)

    def test_heavy_class_is_its_own_process(self):
        discovered = cases("Alpha", 1) + cases("LibraryMotionTests", 3, swift_testing=True) + cases("Beta", 1)
        own = [shard for shard in runner.plan_cases(discovered) if any("LibraryMotionTests/" in case for case in shard)]
        self.assertEqual(own, [cases("LibraryMotionTests", 3, swift_testing=True)])

    def test_empty_duplicate_and_unsupported_identifiers_fail_closed(self):
        for malformed in ([], cases("Alpha", 1) * 2, ["OtherTests.Alpha/testOne"], ["OpalTests.Alpha"], ["warning: no tests"]):
            with self.assertRaises(ValueError):
                runner.plan_cases(malformed)

    def test_discovery_keeps_both_frameworks_and_rejects_bad_test_lines(self):
        expected = cases("Alpha", 1) + ["MailCoreTests.SQLTests/binds(_:)"]
        self.assertEqual(runner.parse_discovery("warning: SDK note\n" + "\n".join(expected)), expected)
        with self.assertRaises(ValueError):
            runner.parse_discovery("OpalTests.Alpha\n")
        with self.assertRaises(ValueError):
            runner.parse_discovery("Acceptance.Alpha/testOne\n")


class AdmissionTests(unittest.TestCase):
    def test_nested_swift_suite_xml_keeps_original_discovery_id(self):
        expected = ["OpalTests.QuestionKeysTests/LibraryKeysTests/itsOwnKeyOpensAndClosesIt()"]
        output = '<testsuites><testsuite tests="1" skipped="0" failures="0" errors="0"><testcase classname="OpalTests.QuestionKeysTests.LibraryKeysTests" name="itsOwnKeyOpensAndClosesIt()"/></testsuite></testsuites>'
        self.assertTrue(runner.assess(expected, output, 0)["ok"])
    @staticmethod
    def legacy(status="passed", executed=1, skipped=0, failures=0, starts=1, terminals=1):
        case = "OpalTests.Legacy/testOne"
        timestamp = "2026-12-07 19:10:47.143."
        suites = ("Selected tests", "OpalTests.xctest", "Legacy")
        lines = [f"Test Suite '{suite}' started at {timestamp}" for suite in suites]
        lines += ["Test Case '-[OpalTests.Legacy testOne]' started."] * starts
        lines += ["Test Case '-[OpalTests.Legacy testOne]' " + status + " (0.001 seconds)."] * terminals
        outcome = "failed" if failures else "passed"
        counts = (f" Executed {executed} tests, with " + (f"{skipped} tests skipped and " if skipped else "")
                  + f"{failures} failures (0 unexpected) in 0.001 (0.002) seconds")
        for suite in reversed(suites):
            lines.extend([f"Test Suite '{suite}' {outcome} at {timestamp}", counts])
        return case, "\n".join(lines)

    def test_xctest_events_preserve_skip_and_failure_and_require_pairing(self):
        case, log = self.legacy()
        self.assertTrue(runner.assess_xctest([case], log, 0)["ok"])
        _, skipped = self.legacy("skipped", skipped=1)
        result = runner.assess_xctest([case], skipped, 0)
        self.assertTrue(result["blocked"])
        self.assertEqual(result["passed"], 0)
        for options in ({"executed": 0}, {"starts": 0}, {"starts": 2}, {"terminals": 2},
                        {"status": "failed", "failures": 2}, {"skipped": 1}, {"status": "skipped"}):
            _, malformed = self.legacy(**options)
            self.assertFalse(runner.assess_xctest([case], malformed, 0)["ok"], options)
        self.assertFalse(runner.assess_xctest([case], "", 0)["ok"])
        self.assertFalse(runner.assess_xctest([case], log, 1)["ok"])

    def test_xctest_requires_complete_and_consistent_suite_summaries(self):
        case, good = self.legacy()
        before_selected, selected = good.rsplit("Test Suite 'Selected tests'", 1)
        _, failure = self.legacy(status="failed", failures=2)
        actual_failure = runner.assess_xctest([case], failure, 1)
        self.assertEqual(actual_failure["counts"]["failures"], 2)
        self.assertFalse(actual_failure["ok"])
        invalid = [
            before_selected, good.rsplit("\n", 1)[0],
            before_selected + "Test Suite 'Selected tests'" + selected.replace("0 failures", "1 failure"),
            good.replace("'OpalTests.xctest' passed", "'OpalTests.xctest' failed"),
            good.replace("'Legacy' passed", "'Legacy' failed"),
            good.replace("passed (0.001 seconds).", "passed ("),
            good.replace("started.\n", "started.truncated\n"),
            good.replace("'OpalTests.xctest' started", "'MailCoreTests.xctest' started"),
        ]
        for text in invalid:
            with self.subTest(text=text):
                self.assertFalse(runner.assess_xctest([case], text, 0)["ok"])
        mail_log = good.replace("OpalTests", "MailCoreTests")
        both = [case, case.replace("OpalTests", "MailCoreTests")]
        self.assertTrue(runner.assess_xctest(both, good + "\n" + mail_log, 0)["ok"])
        displaced = mail_log.replace("MailCoreTests.Legacy", "OpalTests.Legacy")
        self.assertFalse(runner.assess_xctest([case], displaced, 0)["ok"])

    def test_actual_sdk_mixed_xml_and_parameterized_function_are_admitted(self):
        expected = cases("Alpha", 1) + ["OpalTests.ReadyTests/prepares(cookiesFirst:)"]
        result = runner.assess(expected, xml([(case, "") for case in expected]), 0)
        self.assertTrue(result["ok"], result)
        self.assertEqual(result["passed"], 2)
        self.assertTrue(result["observed_exactly_once"])

    def test_zero_exit_without_matching_complete_xml_is_not_a_pass(self):
        expected = cases("Alpha", 1)
        for output in ("", "<testsuites/>", "<testsuites>", xml([]),
                       xml([(expected[0], "")], tests=2), xml([(expected[0], "")] * 2),
                       xml([(expected[0], ""), ("OpalTests.Other/testExtra", "")])):
            self.assertFalse(runner.assess(expected, output, 0)["ok"], output)
        self.assertFalse(runner.assess(expected, xml([(expected[0], "")]), 1)["ok"])

    def test_skips_block_qualification_and_are_not_passes(self):
        expected = cases("Alpha", 1)
        result = runner.assess(expected, xml([(expected[0], '<skipped message="No desktop"/>')], skipped=1), 0)
        self.assertFalse(result["ok"])
        self.assertTrue(result["blocked"])
        self.assertEqual(result["passed"], 0)
        self.assertEqual(result["counts"]["skipped"], 1)

    def test_hidden_nodes_missing_counters_and_root_failures_are_rejected(self):
        expected = cases("Alpha", 1)
        valid = xml([(expected[0], "")])
        malformed = [
            valid.replace(' skipped="0"', '', 1),
            valid.replace('<testsuites>', '<testsuites failures="1">', 1),
            valid.replace('</testcase>', '<wrapper><skipped/></wrapper></testcase>'),
            valid.replace('</testsuite></testsuites>', '<wrapper><testcase classname="OpalTests.Other" name="testExtra"/></wrapper></testsuite></testsuites>'),
        ]
        for output in malformed:
            self.assertFalse(runner.assess(expected, output, 0)["ok"], output)

    def test_full_inventory_requires_known_targets_and_both_frameworks(self):
        complete = cases("Legacy", 1) + cases("Modern", 1, "MailCoreTests", True)
        runner.require_full_inventory(complete)
        for partial in (cases("Legacy", 1), cases("Legacy", 1) + cases("Legacy", 1, "MailCoreTests"),
                        cases("Modern", 1, swift_testing=True) + cases("Modern", 1, "MailCoreTests", True)):
            with self.assertRaises(ValueError):
                runner.require_full_inventory(partial)

    def test_suite_metadata_cannot_hide_terminal_statuses(self):
        expected = cases("Alpha", 1)
        valid = xml([(expected[0], "")])
        for tag in ("failure", "error", "skipped"):
            malformed = valid.replace('</testsuite></testsuites>', '<properties><' + tag + '/></properties></testsuite></testsuites>')
            self.assertFalse(runner.assess(expected, malformed, 0)["ok"], tag)
        ordinary_property = valid.replace('</testsuite></testsuites>', '<properties><property name="failure" value="diagnostic text"/></properties></testsuite></testsuites>')
        self.assertTrue(runner.assess(expected, ordinary_property, 0)["ok"])

    def test_failure_and_summary_mismatch_are_preserved(self):
        expected = cases("Alpha", 1)
        for status in ('<failure message="bad"/>', '<error message="crash"/>'):
            result = runner.assess(expected, xml([(expected[0], status)], failures=1), 1)
            self.assertFalse(result["ok"])
            self.assertEqual(result["passed"], 0)
        self.assertFalse(runner.assess(expected, xml([(expected[0], "")], skipped=1), 0)["ok"])

    def test_actual_sdk_skip_counts_only_the_cases_that_ran(self):
        # Swift Testing 6.4 (library 2403): a suite skipped by `.enabled(if:)`
        # lists each case with <skipped />, and `tests` leaves them out.
        expected = ["OpalTests.Gated/one()", "OpalTests.Gated/two()", "OpalTests.Plain/runs()"]
        output = """<?xml version="1.0" encoding="UTF-8"?>
<testsuites>
  <testsuite name="TestResults" errors="0" tests="1" failures="0" skipped="2" time="0.002610291">
    <testcase classname="OpalTests.Plain" name="runs()" time="0.000261834" />
    <testcase classname="OpalTests.Gated" name="two()" >
      <skipped />
    </testcase>
    <testcase classname="OpalTests.Gated" name="one()" >
      <skipped>never</skipped>
    </testcase>
  </testsuite>
</testsuites>"""
        result = runner.assess(expected, output, 0)
        self.assertNotIn("admission_error", result)
        self.assertTrue(result["blocked"], result)
        self.assertFalse(result["ok"])
        self.assertEqual((result["passed"], result["counts"]["executed"], result["counts"]["skipped"]), (1, 1, 2))
        # A summary counting the skipped cases as run contradicts them.
        self.assertIn("admission_error", runner.assess(expected, output.replace('tests="1"', 'tests="3"'), 0))

    def test_an_opt_in_suite_left_unasked_is_opted_out_not_passed(self):
        nested = "OpalTests.SyncLiveTests/Inner/deeper()"
        expected = [LIVE, nested] + cases("Alpha", 1, swift_testing=True)
        unasked = runner.opted_out(expected, {"PATH": "/bin"})
        self.assertEqual(unasked, {LIVE, nested})
        output = xml([(LIVE, SKIPPED), (nested, SKIPPED), (expected[2], "")], skipped=2)
        result = runner.assess(expected, output, 0, unasked)
        self.assertTrue(result["ok"], result)
        self.assertFalse(result["blocked"])
        self.assertEqual(result["passed"], 1)
        self.assertEqual(sorted(result["opted_out"]), sorted([LIVE, nested]))
        self.assertEqual(result["counts"]["skipped"], 2)

    def test_an_opt_in_suite_must_run_once_asked_and_never_hides_other_trouble(self):
        expected = [LIVE] + cases("Alpha", 1, swift_testing=True)
        skipped = xml([(LIVE, SKIPPED), (expected[1], "")], skipped=1)
        # Asked for, a skip is one that should have run.
        asked = runner.assess(expected, skipped, 0, runner.opted_out(expected, {"OPAL_SYNC_LIVE": "1"}))
        self.assertTrue(asked["blocked"])
        self.assertFalse(asked["ok"])
        self.assertEqual(asked["opted_out"], [])
        unasked = runner.opted_out(expected, {})
        # Missing from the result, it never ran: not admitted.
        missing = runner.assess(expected, xml([(expected[1], "")]), 0, unasked)
        self.assertFalse(missing["ok"] or missing["blocked"])
        # A real failure fails, of the opt-in suite or beside it.
        failed = runner.assess(expected, xml([(LIVE, '<failure message="bad"/>'), (expected[1], "")], failures=1), 1, unasked)
        self.assertFalse(failed["ok"] or failed["blocked"])
        beside = runner.assess(expected, xml([(LIVE, SKIPPED), (expected[1], '<failure message="bad"/>')], skipped=1, failures=1), 1, unasked)
        self.assertFalse(beside["ok"] or beside["blocked"])
        # Another skip still blocks.
        other = cases("Beta", 1, swift_testing=True)
        both = runner.assess(expected + other, xml([(LIVE, SKIPPED), (expected[1], ""), (other[0], SKIPPED)], skipped=2), 0, unasked)
        self.assertTrue(both["blocked"])
        self.assertEqual(both["opted_out"], [LIVE])
        # A suite that half ran was not skipped by its gate: it blocks.
        second = "OpalTests.SyncLiveTests/second()"
        half = runner.assess([LIVE, second], xml([(LIVE, ""), (second, SKIPPED)], skipped=1), 0, runner.opted_out([LIVE, second], {}))
        self.assertTrue(half["blocked"])
        self.assertEqual(half["opted_out"], [])

    def test_a_named_skip_is_recorded_with_its_reason_and_any_other_blocks(self):
        named = "OpalTests.CallStageZoomTests/whoIsThere()"
        single = "OpalTests.PasswordManagersTests/unlockPasswordKeychainRoundTrip()"
        beside = "OpalTests.PasswordManagersTests/another()"
        expected = [named, single, beside]
        result = runner.assess(expected, xml([(named, SKIPPED), (single, SKIPPED), (beside, "")], skipped=2), 0)
        self.assertTrue(result["ok"], result)
        self.assertEqual(result["passed"], 1)
        self.assertEqual([row["id"] for row in result["named_skips"]], [named, single])
        self.assertTrue(all(row["needs"] for row in result["named_skips"]))
        # A case beside a named one has no name of its own.
        other = runner.assess(expected, xml([(named, SKIPPED), (single, ""), (beside, SKIPPED)], skipped=2), 0)
        self.assertTrue(other["blocked"])
        self.assertFalse(other["ok"])
        # A name excuses a skip, never a failure or a missing case.
        failed = runner.assess(expected, xml([(named, '<failure message="bad"/>'), (single, SKIPPED), (beside, "")], skipped=1, failures=1), 1)
        self.assertFalse(failed["ok"] or failed["blocked"])
        missing = runner.assess(expected, xml([(single, SKIPPED), (beside, "")], skipped=1), 0)
        self.assertFalse(missing["ok"] or missing["blocked"])

    def test_every_named_skip_is_a_suite_or_case_that_can_skip_itself(self):
        root = Path(__file__).resolve().parents[2]
        for name in runner.NAMED_SKIPS:
            suite, _, case = name.partition("/")
            target, short = suite.split(".", 1)
            declared = [text for text in (path.read_text() for path in (root / "Tests" / target).rglob("*.swift"))
                        if re.search(r"^\s*(?:@MainActor\s+)?(?:@Suite(?:\([^\n]*\))?\s+)?(?:final )?(?:struct|class) " + re.escape(short) + r"\b", text, re.M)]
            self.assertEqual(len(declared), 1, name)
            self.assertRegex(declared[0], r"\.enabled\(|XCTSkip", name)
            if case:
                self.assertRegex(declared[0], r"\bfunc " + re.escape(case.split("(")[0]) + r"\b", name)

    def test_a_case_that_failed_in_several_places_keeps_the_others_results(self):
        expected = cases("Alpha", 2, swift_testing=True)
        twice = '<failure message="one"/><failure message="two"/>'
        result = runner.assess(expected, xml([(expected[0], twice), (expected[1], "")], failures=2), 1)
        self.assertNotIn("admission_error", result)
        self.assertEqual((result["passed"], result["counts"]["failures"]), (1, 2))
        self.assertFalse(result["ok"] or result["blocked"])
        mixed = runner.assess(expected, xml([(expected[0], '<failure message="one"/><skipped/>'), (expected[1], "")], skipped=1, failures=1), 1)
        self.assertIn("admission_error", mixed)

    def test_opt_in_suites_are_gated_by_their_own_variable_in_source(self):
        root = Path(__file__).resolve().parents[2]
        for suite, variable in runner.OPT_IN.items():
            target, name = suite.split(".", 1)
            sources = [path.read_text() for path in (root / "Tests" / target).rglob("*.swift")]
            declared = [text for text in sources if re.search(r"^\s*(?:@MainActor\s+)?struct " + re.escape(name) + r"\b", text, re.M)]
            self.assertEqual(len(declared), 1, suite)
            gate = r'@Suite\([^\n]*\.enabled\(if: ProcessInfo\.processInfo\.environment\["' + re.escape(variable) + r'"\] != nil\)\)\s*(?:@MainActor\s+)?struct ' + re.escape(name) + r"\b"
            self.assertRegex(declared[0], gate, suite)


class IsolationAndArtifactsTests(unittest.TestCase):
    def test_every_native_process_gets_fresh_matching_probe_and_webkit_flags(self):
        env = runner.native_environment("opal-ci-owned-123", {"PATH": "/bin", "OPAL_PROBE": "owner", "OPAL_TEST_KEYCHAIN": "1", "OPAL_ENGINE": "chromium"})
        self.assertEqual(env["OPAL_PROBE"], "opal-ci-owned-123")
        self.assertEqual(env["OPAL_SWITCH_ISOLATE_WEBKIT"], "1")
        self.assertEqual(env["OPAL_ENGINE"], "webkit")
        self.assertNotIn("OPAL_TEST_KEYCHAIN", env)
        with self.assertRaises(ValueError):
            runner.native_environment("test")

    def test_repeated_named_results_keep_unique_immutable_logs(self):
        with tempfile.TemporaryDirectory() as temporary:
            result = Path(temporary) / "results.json"
            folders = [runner.new_log_folder(result) for _ in range(3)]
            for index, folder in enumerate(folders):
                (folder / "shard-00.log").write_text(str(index))
            self.assertEqual(len(set(folders)), 3)
            self.assertEqual([(folder / "shard-00.log").read_text() for folder in folders], ["0", "1", "2"])

    def test_timeout_is_a_recorded_failure_not_a_retry_or_hang(self):
        with tempfile.TemporaryDirectory() as temporary:
            log = Path(temporary) / "timeout.log"
            result = runner.run_process([sys.executable, "-c", "import time; print('started',flush=True); time.sleep(10)"], Path(temporary), dict(os.environ), log, 0.15)
            self.assertTrue(result["timed_out"])
            self.assertNotEqual(result["exit_code"], 0)
            self.assertIn("started", log.read_text())

    def test_full_run_is_refused_on_owner_desktop_before_discovery(self):
        with mock.patch.dict(os.environ, {"GITHUB_ACTIONS": "false", "RUNNER_ENVIRONMENT": ""}), redirect_stderr(io.StringIO()):
            with self.assertRaises(SystemExit) as stopped:
                runner.main([])
        self.assertEqual(stopped.exception.code, 2)

    def test_interrupt_terminates_owned_process_and_is_not_a_timeout(self):
        original = subprocess.Popen.wait
        interrupted = False
        def interrupt_once(process, *args, **kwargs):
            nonlocal interrupted
            if not interrupted:
                interrupted = True
                raise KeyboardInterrupt
            return original(process, *args, **kwargs)
        with tempfile.TemporaryDirectory() as temporary, mock.patch.object(subprocess.Popen, "wait", new=interrupt_once):
            result = runner.run_process([sys.executable, "-c", "import time; time.sleep(30)"],
                                        Path(temporary), dict(os.environ), Path(temporary) / "interrupt.log", 5)
        self.assertEqual(result["exit_code"], 130)
        self.assertTrue(result["interrupted"])
        self.assertFalse(result["timed_out"])

    def test_cli_preserves_skipped_selection_as_blocked_exit_two(self):
        with tempfile.TemporaryDirectory() as temporary:
            result_file = Path(temporary) / "blocked.json"
            selected = "OpalTests.Alpha/testOne()"
            def fake_native(command, cwd, env, log, timeout):
                if "list" in command:
                    log.write_text(selected + "\nMailCoreTests.Beta/testTwo()\n")
                else:
                    log.write_text("Synthetic skipped result\n")
                    Path(command[-1]).write_text(xml([(selected, '<skipped message="unavailable"/>')], skipped=1))
                return {"exit_code": 0, "timed_out": False, "interrupted": False, "command": command}
            with mock.patch.object(runner, "source_identity", return_value="frozen"), \
                    mock.patch.object(runner, "run_process", side_effect=fake_native):
                self.assertEqual(runner.main(["--filter", "Alpha", "--results", str(result_file)]), 2)
            record = __import__("json").loads(result_file.read_text())
            self.assertFalse(record["ok"])
            self.assertTrue(record["blocked"])
            self.assertEqual(record["passed"], 0)
            self.assertEqual(record["skipped"], 1)

    def test_cli_admits_a_filter_with_an_unasked_opt_in_suite_and_runs_it_when_asked(self):
        other = "OpalTests.Alpha/testOne()"
        def fake_native(command, cwd, env, log, timeout):
            # The suite's own gate, as Swift Testing evaluates it.
            if "list" in command:
                log.write_text(f"{LIVE}\n{other}\nMailCoreTests.Beta/testTwo()\n")
            else:
                log.write_text("Synthetic result\n")
                live = "" if "OPAL_SYNC_LIVE" in env else SKIPPED
                Path(command[-1]).write_text(xml([(LIVE, live), (other, "")], skipped=int(bool(live))))
            return {"exit_code": 0, "timed_out": False, "interrupted": False, "command": command}
        for asked, code in ((False, 0), (True, 0)):
            with self.subTest(asked=asked), tempfile.TemporaryDirectory() as temporary:
                result_file = Path(temporary) / "opt-in.json"
                environment = {key: value for key, value in os.environ.items() if key != "OPAL_SYNC_LIVE"}
                if asked:
                    environment["OPAL_SYNC_LIVE"] = "1"
                with mock.patch.dict(os.environ, environment, clear=True), \
                        mock.patch.object(runner, "source_identity", return_value="frozen"), \
                        mock.patch.object(runner, "run_process", side_effect=fake_native), redirect_stdout(io.StringIO()):
                    self.assertEqual(runner.main(["--filter", "SyncLiveTests|Alpha", "--results", str(result_file)]), code)
                record = __import__("json").loads(result_file.read_text())
                self.assertTrue(record["ok"])
                self.assertEqual(record["passed"], 2 if asked else 1)
                self.assertEqual(record["opted_out"], [] if asked else [{"id": LIVE, "needs": "OPAL_SYNC_LIVE"}])

    def test_development_mail_policy_rejects_unexpected_skip_and_usage_error(self):
        known = next(iter(mail_development.KNOWN_OPT_INS))
        record = {"blocked": True, "ok": False, "planned_exactly_once": True, "source_unchanged": True,
                  "shards": [{"blocked": True, "observed": [{"id": known, "status": "skipped"}]}]}
        self.assertTrue(mail_development.expected_block(record))
        record["shards"][0]["observed"].append({"id": "MailCoreTests.Required/testNew()", "status": "skipped"})
        self.assertFalse(mail_development.expected_block(record))
        self.assertFalse(mail_development.expected_block({}))
        self.assertFalse(mail_development.expected_block({"blocked": True}))

    def test_sigterm_uses_the_owned_process_interruption_path(self):
        import signal
        previous = signal.getsignal(signal.SIGTERM)
        def terminate(command, cwd, env, log, timeout):
            handler = signal.getsignal(signal.SIGTERM)
            self.assertTrue(callable(handler))
            with self.assertRaises(KeyboardInterrupt):
                handler(signal.SIGTERM, None)
            return {"exit_code": 130, "interrupted": True}
        with mock.patch.object(runner, "run_process_owned", side_effect=terminate):
            self.assertTrue(runner.run_process([], None, None, None, 1)["interrupted"])
        self.assertEqual(signal.getsignal(signal.SIGTERM), previous)

    def test_filter_cannot_disguise_a_complete_owner_desktop_run(self):
        with tempfile.TemporaryDirectory() as temporary:
            result_file = Path(temporary) / "result.json"
            calls = []
            def discovery_only(command, cwd, env, log, timeout):
                calls.append(command)
                log.write_text("OpalTests.Alpha/testOne\nMailCoreTests.Beta/testTwo()\n")
                return {"exit_code": 0, "timed_out": False, "command": command}
            with mock.patch.dict(os.environ, {"GITHUB_ACTIONS": "false", "RUNNER_ENVIRONMENT": ""}), mock.patch.object(runner, "source_identity", return_value="frozen"), \
                    mock.patch.object(runner, "run_process", side_effect=discovery_only), \
                    redirect_stderr(io.StringIO()):
                self.assertEqual(runner.main(["--filter", ".*", "--results", str(result_file)]), 1)
            self.assertEqual(len(calls), 1, "No test shard may launch after a full-filter isolation refusal")
            result = __import__("json").loads(result_file.read_text())
            self.assertFalse(result["ok"])
            self.assertIn("disposable desktop", result["error"])

    def test_real_noncode_test_inputs_change_the_source_identity(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            subprocess.run(["git", "init", "-q", str(root)], check=True)
            before = runner.source_identity(root)
            for name in ("build.sh", "Skills/example/SKILL.md", "docs/privacy.md"):
                path = root / name
                path.parent.mkdir(parents=True, exist_ok=True)
                path.write_text("runtime input\n")
                after = runner.source_identity(root)
                self.assertNotEqual(before, after, name)
                before = after

    def test_timeout_kills_same_group_child_after_parent_exits_on_term(self):
        with tempfile.TemporaryDirectory() as temporary:
            folder = Path(temporary)
            pid_file = folder / "child.pid"
            child = "import signal,time; signal.signal(signal.SIGTERM,signal.SIG_IGN); time.sleep(30)"
            parent = "import subprocess,sys,time,pathlib; child=subprocess.Popen([sys.executable,'-c'," + repr(child) + "]); pathlib.Path(" + repr(str(pid_file)) + ").write_text(str(child.pid)); time.sleep(30)"
            result = runner.run_process([sys.executable, "-c", parent], folder, dict(os.environ), folder / "parent.log", 0.4)
            pid = int(pid_file.read_text())
            def alive():
                try: os.kill(pid, 0); return True
                except ProcessLookupError: return False
            try:
                limit = __import__("time").monotonic() + 2
                while alive() and __import__("time").monotonic() < limit:
                    __import__("time").sleep(0.02)
                self.assertTrue(result["timed_out"])
                self.assertFalse(alive(), "Group child survived after its leader exited on SIGTERM")
            finally:
                if alive(): os.kill(pid, __import__("signal").SIGKILL)

    def test_doc_only_change_does_not_change_source_identity(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            subprocess.run(["git", "init", "-q", str(root)], check=True)
            (root / "Sources").mkdir()
            (root / "Sources/a.swift").write_text("let a = 1\n")
            first = runner.source_identity(root)
            (root / "README.md").write_text("Documentation\n")
            self.assertEqual(first, runner.source_identity(root))
            (root / "Sources/a.swift").write_text("let a = 2\n")
            self.assertNotEqual(first, runner.source_identity(root))


if __name__ == "__main__":
    unittest.main()
