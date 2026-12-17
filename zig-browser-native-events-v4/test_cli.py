import json
import subprocess
import sys
import unittest

BIN = sys.argv.pop(1)

def invoke(arg):
    return subprocess.run([BIN, arg], capture_output=True, timeout=3, check=False)

class EventFixture(unittest.TestCase):
    def test_two_clicks_have_tree_order_conditional_default_and_once(self):
        p = invoke("journey")
        self.assertEqual(0, p.returncode, p.stderr)
        output = json.loads(p.stdout)
        self.assertEqual([10,20,31,30,32,21,11,10,20,31,32,21,11],
                         [x["listener"] for x in output["trace"]])
        self.assertEqual(["capturing","capturing","at_target","at_target","at_target","bubbling","bubbling"],
                         [x["phase"] for x in output["trace"][:7]])
        self.assertEqual([1,2,3,3,3,2,1], [x["current_target"] for x in output["trace"][:7]])
        self.assertTrue(all(x["target"] == 3 for x in output["trace"]))
        self.assertTrue(output["first"]["default_prevented"])
        self.assertFalse(output["second"]["default_prevented"])
        self.assertEqual(0, output["queue_remaining"])
        self.assertEqual(p.stdout, invoke("journey").stdout)

    def test_non_bubbling_and_non_cancelable_event(self):
        output = json.loads(invoke("quiet").stdout)
        self.assertEqual(5, output["first"]["invoked"])
        self.assertFalse(output["first"]["default_prevented"])
        self.assertEqual(["capturing","capturing","at_target","at_target","at_target"],
                         [x["phase"] for x in output["trace"][:5]])

    def test_callback_rejection_retries_identically_no_partial_trace(self):
        success = json.loads(invoke("journey").stdout)
        retry = json.loads(invoke("rollback").stdout)
        self.assertTrue(retry["rolled_back"])
        self.assertEqual(success["trace"], retry["trace"])
        self.assertEqual(success["first"], retry["first"])

    def test_microtask_checkpoint_and_node_cancellation(self):
        p = invoke("microtask")
        self.assertEqual(0, p.returncode, p.stderr)
        output = json.loads(p.stdout)
        self.assertEqual(2, output["generation"])
        self.assertEqual(2, output["summary"]["dispatched"])
        self.assertEqual(5, output["summary"]["invoked"])
        self.assertEqual(1, output["summary"]["microtasks_executed"])
        self.assertEqual(1, output["summary"]["microtasks_cancelled"])
        self.assertEqual(0, output["queue_remaining"])
        self.assertEqual(0, output["microtasks_remaining"])
        self.assertEqual(
            [
                {"kind": "event", "id": 10, "node": 1},
                {"kind": "event", "id": 30, "node": 3},
                {"kind": "event", "id": 21, "node": 2},
                {"kind": "microtask", "id": 202, "node": 3},
                {"kind": "event", "id": 40, "node": 3},
                {"kind": "event", "id": 41, "node": 1},
            ],
            output["trace"],
        )
        self.assertEqual(p.stdout, invoke("microtask").stdout)

    def test_visible_action_parity_across_modalities(self):
        p = invoke("parity")
        self.assertEqual(0, p.returncode, p.stderr)
        output = json.loads(p.stdout)
        self.assertTrue(output["parity"])
        self.assertEqual(2, output["generation"])
        self.assertEqual(1, output["summary"]["microtasks_executed"])
        self.assertEqual(1, output["summary"]["microtasks_cancelled"])
        self.assertEqual(p.stdout, invoke("parity").stdout)

    def test_unknown_fixture_rejected_without_a_frame(self):
        result = invoke("unknown")
        self.assertNotEqual(result.returncode, 0)
        self.assertEqual(b"", result.stdout)
        self.assertIn(b"Usage", result.stderr)

if __name__ == "__main__":
    unittest.main(verbosity=2)
