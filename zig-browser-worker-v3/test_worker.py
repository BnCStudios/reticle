import json
import os
from pathlib import Path
import signal
import subprocess
import sys
import time
import unittest
from unittest.mock import patch

from controller import Controller, DeadlineReader, Rejected, validated_payload


class WorkerTest(unittest.TestCase):
    def test_real_cli_reports_two_sigkills_and_recovery(self):
        result = subprocess.run(
            [sys.executable, "-B", str(Path(__file__).with_name("controller.py")), "demo"],
            capture_output=True, text=True, timeout=8, check=True,
        )
        self.assertEqual(result.stderr, "")
        report = json.loads(result.stdout)
        steps = report["transitions"]
        self.assertEqual([step["generation"] for step in steps], [1, 1, 1, 1, 2])
        self.assertEqual(
            [step["outcome"] for step in steps],
            ["published", "terminated-before-request", "terminated-after-reply", "rejected", "published"],
        )
        self.assertEqual([steps[i]["worker_status"] for i in (1, 2)], [-signal.SIGKILL] * 2)
        self.assertEqual(report["current"]["fixture"], "garden-room")
        self.assertEqual([n["text"] for n in report["current"]["nodes"] if n["action"]], ["Continue"])

    def test_only_native_validated_frames_publish_and_no_partial_mutation(self):
        controller = Controller()
        self.assertEqual(controller.load("reading-room").code, "published")
        prior = controller.current
        for fault in ["before-request", "after-reply"]:
            result = controller.load("garden-room", fault=fault)
            self.assertEqual(result.worker_status, -signal.SIGKILL)
            self.assertIs(controller.current, prior)
        self.assertEqual(controller.load("bad-document").code, "rejected")
        self.assertIs(controller.current, prior)
        self.assertEqual(controller.load("garden-room").code, "published")
        self.assertIsNot(controller.current, prior)

    def test_unknown_and_nonstring_inputs_never_launch_worker(self):
        controller = Controller()
        with patch("controller.subprocess.Popen") as spawn:
            for fixture in ["https://example.test", [], None, "../worker", "reading-room\ngarden-room"]:
                self.assertEqual(controller.load(fixture).code, "unavailable")
            self.assertEqual(controller.load("reading-room", fault={}).code, "unavailable")
        spawn.assert_not_called()

    def test_real_stopped_worker_hits_deadline_is_killed_and_preserves_current(self):
        controller = Controller()
        self.assertEqual(controller.load("reading-room").code, "published")
        prior = controller.current
        real_spawn = subprocess.Popen
        started = []

        def stop_at_launch(*args, **kwargs):
            process = real_spawn(*args, **kwargs)
            started.append(process)
            os.killpg(process.pid, signal.SIGSTOP)
            return process

        start = time.monotonic()
        with patch("controller.subprocess.Popen", side_effect=stop_at_launch), patch("controller.TIME_LIMIT", 0.25):
            result = controller.load("garden-room")
        self.assertLess(time.monotonic() - start, 2.0)
        self.assertEqual(result.code, "rejected")
        self.assertEqual(result.worker_status, -signal.SIGKILL)
        self.assertEqual(started[0].poll(), -signal.SIGKILL)
        self.assertIs(controller.current, prior)

    def test_incomplete_extra_and_overlong_pipe_records_are_rejected(self):
        for stream_data, operation in [
            (b"dangling", lambda reader: reader.take(16)),
            (b"extra", lambda reader: reader.require_eof()),
            (b"x" * 64, lambda reader: reader.line()),
        ]:
            with self.subTest(stream_data=stream_data):
                reading, writing = os.pipe()
                os.write(writing, stream_data)
                os.close(writing)
                with os.fdopen(reading, "rb") as stream, self.assertRaises(Rejected):
                    operation(DeadlineReader(stream, time.monotonic() + 1))

    def test_validation_rejects_duplicate_fields_incorrect_parent_and_handle_alias(self):
        root = {"kind": "root", "parent": None, "text": "", "action": None, "disabled": False}
        button = {"kind": "button", "parent": 0, "text": "Join", "action": 2, "disabled": False}
        bad = [
            b'{"schema":1,"schema":1,"generation":1,"nodes":[]}',
            json.dumps({"schema": 1, "generation": 1, "nodes": [root, {**button, "parent": 1}]}).encode(),
            json.dumps({"schema": 1, "generation": 1, "nodes": [root, button, button]}).encode(),
        ]
        for candidate in bad:
            with self.subTest(candidate=candidate), self.assertRaises(Rejected):
                validated_payload(candidate)
