import json
from pathlib import Path
import subprocess
import sys
import unittest
from unittest.mock import patch

import compare

CLI = Path(__file__).with_name("compare.py").resolve()


def cli(*args):
    return subprocess.run([sys.executable, "-B", str(CLI), *args], capture_output=True, timeout=10, check=False)


class NativeEngineComparison(unittest.TestCase):
    def test_real_cli_exercises_both_native_engines_and_observes_schedule(self):
        result = cli()
        self.assertEqual((result.returncode, result.stderr), (0, b""))
        output = json.loads(result.stdout)
        self.assertIsNone(output["production_choice"])
        self.assertEqual(len(output["fixture_sha256"]), 64)
        jsc = output["engines"]["javascriptcore"]
        duktape = output["engines"]["duktape"]
        for engine in (jsc, duktape):
            self.assertEqual(engine["status"], "verified")
            self.assertTrue(all(engine["checks"].values()))
            self.assertEqual(engine["callback_trace"], ["enter:confirm", "listener:confirm", "leave:confirm"])
        self.assertEqual(jsc["schedule"], {"same_evaluation": ["sync"], "next_evaluation": ["sync", "microtask"]})
        self.assertEqual(duktape["schedule"], {"same_evaluation": ["sync"], "next_evaluation": ["sync"]})

    def test_cli_has_no_arbitrary_script_argument(self):
        result = cli("--script", "42")
        self.assertEqual((result.returncode, result.stdout), (2, b""))
        self.assertIn(b"unrecognized arguments", result.stderr)

    def test_both_adapters_reject_non_fixture_source_before_engine_access(self):
        for engine in (compare.Jsc, compare.Duktape):
            with self.subTest(engine=engine):
                instance = object.__new__(engine)
                with self.assertRaisesRegex(ValueError, "only known"):
                    instance.evaluate("42")

    def test_missing_library_is_not_a_verified_observation(self):
        with patch.object(compare.c, "CDLL", side_effect=OSError("unavailable")):
            data = compare.collect()
        self.assertEqual({item["status"] for item in data["engines"].values()}, {"unavailable"})
        self.assertIsNone(data["production_choice"])


if __name__ == "__main__":
    unittest.main(verbosity=2)
