"""Exercise the Sinebar codec via distinct real browser and verifier processes."""

import json
from pathlib import Path
import struct
import subprocess
import sys
import tempfile
import unittest


BROWSER = Path(sys.argv.pop(1)).resolve()
EVIDENCE = Path(sys.argv.pop(1)).resolve()
SCENARIO = (Path(__file__).parent / "src" / "scenario.txt").read_bytes()
STEP_COUNT = SCENARIO.count(b"\n")


def child(argv, data, *, check=True):
    return subprocess.run(argv, input=data, capture_output=True, timeout=5, check=check)


class SinebarFixtureReplay(unittest.TestCase):
    def setUp(self):
        scratch = tempfile.TemporaryDirectory()
        self.addCleanup(scratch.cleanup)
        self.path = Path(scratch.name) / "fixture.sbtr"
        self.first = child([BROWSER], SCENARIO).stdout
        self.trace = child([EVIDENCE, "record"], self.first).stdout
        self.path.write_bytes(self.trace)

    def replay(self, observed, *, check=True):
        return child([EVIDENCE, "replay", self.path], observed, check=check)

    def test_records_native_session_and_replays_every_step_after_restart(self):
        self.assertEqual(self.trace[:4], b"SBTR")
        self.assertEqual(int.from_bytes(self.trace[4:6], "little"), 1)
        self.assertEqual(int.from_bytes(self.trace[14:18], "little"), STEP_COUNT)
        frames = [json.loads(line) for line in self.first.splitlines()]
        self.assertEqual(len(frames), 16)
        self.assertEqual(frames[4], {"value": "page-12"})
        self.assertEqual(frames[7], {"value": None})
        self.assertEqual(frames[8], frames[10])
        self.assertEqual(frames[13], {"error": "StaleAction"})
        self.assertEqual(frames[-1]["revision"], 5)
        self.assertFalse(frames[-1]["actions"][0]["enabled"])
        second = child([BROWSER], SCENARIO).stdout
        self.assertEqual(json.loads(self.replay(second).stdout),
                         {"status": "pass", "validated_steps": STEP_COUNT, "total_steps": STEP_COUNT})
        self.assertEqual(child([EVIDENCE, "record"], second).stdout, self.trace)

    def test_change_only_final_live_browser_observation_and_reject(self):
        commands = SCENARIO.splitlines()
        commands[-1] = b"view 2"
        changed = child([BROWSER], b"\n".join(commands) + b"\n").stdout
        self.assertEqual(changed.splitlines()[:-1], self.first.splitlines()[:-1])
        result = self.replay(changed, check=False)
        self.assertEqual(result.returncode, 1)
        self.assertEqual(result.stdout, b"")
        self.assertIn(b"changed browser output at step 16", result.stderr)
        self.assertIn(b"ObservationMismatch", result.stderr)

    def test_structurally_valid_trace_prefix_does_not_pass(self):
        offset = 18
        for _ in range(STEP_COUNT - 1):
            offset += 4 + struct.unpack_from("<I", self.trace, offset)[0]
        prefix = self.trace[:14] + struct.pack("<I", STEP_COUNT - 1) + self.trace[18:offset]
        self.path.write_bytes(prefix)
        result = self.replay(self.first, check=False)
        self.assertEqual(result.returncode, 1)
        self.assertEqual(result.stdout, b"")
        self.assertIn(b"WrongTraceStepCount", result.stderr)

    def test_sinebar_rejects_a_truncated_final_record(self):
        self.path.write_bytes(self.trace[:-1])
        result = self.replay(self.first, check=False)
        self.assertEqual(result.returncode, 1)
        self.assertEqual(result.stdout, b"")
        self.assertIn(b"TruncatedTrace", result.stderr)

    def test_replay_rejects_missing_or_extra_browser_output(self):
        rows = self.first.splitlines(keepends=True)
        shortened = self.replay(b"".join(rows[:-1]), check=False)
        self.assertEqual(shortened.returncode, 1)
        self.assertIn(b"IncompleteOutputSteps", shortened.stderr)
        longer = self.replay(self.first + rows[-1], check=False)
        self.assertEqual(longer.returncode, 1)
        self.assertIn(b"ExtraOutputSteps", longer.stderr)
        self.assertEqual(shortened.stdout, b"")
        self.assertEqual(longer.stdout, b"")


if __name__ == "__main__":
    unittest.main(verbosity=2)
