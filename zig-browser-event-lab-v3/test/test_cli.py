import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest
from xml.etree import ElementTree as ET

EXE = str(Path(sys.argv.pop(1)).resolve())
SVG = "{http://www.w3.org/2000/svg}"


class EventRuntime(unittest.TestCase):
    def activate(self, *args, env=None):
        return subprocess.run([EXE, "activate", *args], capture_output=True, timeout=6, env=env)

    def test_all_modalities_share_one_committed_frame(self):
        for modality in ("keyboard", "pointer", "agent"):
            with self.subTest(modality=modality):
                run = self.activate("1", "7", modality)
                self.assertEqual(run.returncode, 0, run.stderr)
                out = json.loads(run.stdout)
                self.assertEqual(out["revision"], 2)
                self.assertEqual(out["visual"]["revision"], out["agent"]["revision"])
                self.assertEqual(out["visual"]["id"], out["agent"]["id"])
                root = ET.fromstring(out["visual"]["svg"])
                self.assertEqual(root.attrib["data-revision"], str(out["revision"]))
                self.assertEqual(root.find(f"{SVG}g").attrib["id"], "n7")
                self.assertEqual(root.find(f"{SVG}g/{SVG}text").text, out["agent"]["label"])
                self.assertEqual(out["agent"]["label"], f"Selected by {modality}")

    def test_fresh_processes_repeat_exact_task_order(self):
        outputs = [self.activate("1", "7", "agent") for _ in range(15)]
        for run in outputs:
            self.assertEqual(run.returncode, 0, run.stderr)
            self.assertEqual(run.stdout, outputs[0].stdout)
        out = json.loads(outputs[0].stdout)
        self.assertEqual([step["phase"] for step in out["trace"]], [
            "listener", "dispatch_return", "microtask", "promise_reaction",
            "next_task", "task_microtask"
        ])

    def test_bad_requests_do_not_run_script_or_publish(self):
        missing_node = {**os.environ, "PATH": ""}
        cases = [
            (("0", "7", "agent"), b"StaleRevision"),
            (("1", "9", "agent"), b"InvalidTarget"),
            (("1", "7", "unexpected"), b"InvalidInput"),
            (("1", "7", "agent", "unexpected"), b"ExpectedActivation"),
        ]
        for args, error in cases:
            with self.subTest(args=args):
                run = self.activate(*args, env=missing_node)
                self.assertNotEqual(run.returncode, 0)
                self.assertIn(error, run.stderr)
                self.assertEqual(run.stdout, b"")

    def test_deterministic_script_work_budget_fails_without_frame_and_recovers(self):
        stable = self.activate("1", "7", "agent")
        self.assertEqual(stable.returncode, 0, stable.stderr)
        for budget in range(6):
            with self.subTest(budget=budget):
                run = self.activate("1", "7", "agent", "--work-limit", str(budget))
                self.assertNotEqual(run.returncode, 0)
                self.assertEqual(run.stdout, b"")
                self.assertEqual(run.stderr, b"zig-event-lab: WorkLimit\n")
        full = self.activate("1", "7", "agent", "--work-limit", "6")
        self.assertEqual(full.returncode, 0, full.stderr)
        self.assertEqual(full.stdout, stable.stdout)

    def test_ambient_node_options_not_inherited(self):
        with tempfile.TemporaryDirectory() as tmp:
            env = {**os.environ, "NODE_OPTIONS": f"--require={tmp}/missing.js"}
            run = self.activate("1", "7", "agent", env=env)
            self.assertEqual(run.returncode, 0, run.stderr)


if __name__ == "__main__":
    unittest.main()
