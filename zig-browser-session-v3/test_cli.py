"""Run the real bounded session CLI against synthetic local fixture pages."""

import json
import os
import selectors
import subprocess
import sys
import unittest


EXE = sys.argv.pop(1)
if not os.path.isabs(EXE):
    EXE = os.path.abspath(EXE)


def run(*commands):
    result = subprocess.run(
        [EXE], input="\n".join(commands) + "\n",
        capture_output=True, text=True, check=True, timeout=5,
    )
    if result.stderr:
        raise AssertionError(result.stderr)
    replies = [json.loads(line) for line in result.stdout.splitlines()]
    if len(replies) != len(commands):
        raise AssertionError((commands, replies))
    return replies


class BrowserSession(unittest.TestCase):
    def test_responses_arrive_before_stdin_is_closed(self):
        with subprocess.Popen(
            [EXE], stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.PIPE,
        ) as child:
            try:
                with selectors.DefaultSelector() as ready:
                    ready.register(child.stdout, selectors.EVENT_READ)
                    for command, key in ((b"open home", "opened"), (b"view 1", "revision")):
                        child.stdin.write(command + b"\n")
                        child.stdin.flush()
                        self.assertTrue(ready.select(5), "no response while the session was still open")
                        self.assertEqual(json.loads(child.stdout.readline())[key], 1)
                child.stdin.close()
                self.assertEqual(child.wait(timeout=5), 0)
            finally:
                if child.poll() is None:
                    child.kill()

    def test_oversized_line_is_rejected_before_dispatch(self):
        result = subprocess.run(
            [EXE], input="open home" + " " * 4096 + "\n",
            capture_output=True, text=True, timeout=5,
        )
        self.assertEqual(result.returncode, 1)
        self.assertEqual(result.stdout, "")
        self.assertEqual(result.stderr, "zig-browser-session: CommandTooLong\n")

    def test_action_map_is_projected_from_fixture_html(self):
        opened, home, _, library = run(
            "open home", "view 1", "goto 1 library", "view 1",
        )
        self.assertEqual(opened, {"opened": 1})
        self.assertEqual(
            [(row["name"], row["enabled"]) for row in home["actions"]],
            [("Read now", True), ("Unavailable", False)],
        )
        self.assertEqual([row["name"] for row in library["actions"]], ["Keep reading"])

    def test_back_and_forward_publish_fresh_frames(self):
        _, _, library, _, home, _, again = run(
            "open home", "goto 1 library", "view 1", "back 1", "view 1",
            "forward 1", "view 1",
        )
        self.assertEqual([v["revision"] for v in (library, home, again)], [2, 3, 4])
        self.assertEqual([v["page"] for v in (library, home, again)], ["library", "home", "library"])
        self.assertTrue(home["can_forward"])
        self.assertFalse(home["can_back"])
        self.assertTrue(again["can_back"])
        self.assertFalse(again["can_forward"])

    def test_new_navigation_discards_forward_branch(self):
        _, _, _, _, view, reject = run(
            "open home", "goto 1 library", "back 1", "goto 1 checkout",
            "view 1", "forward 1",
        )
        self.assertEqual(view["page"], "checkout")
        self.assertFalse(view["can_forward"])
        self.assertEqual(reject, {"error": "NoForward"})

    def test_parse_failure_preserves_published_frame_and_forward_branch(self):
        _, _, _, before, reject, after, _, restored = run(
            "open home", "goto 1 library", "back 1", "view 1", "goto 1 invalid",
            "view 1", "forward 1", "view 1",
        )
        self.assertEqual(reject, {"error": "DocumentRejected"})
        self.assertEqual(before, after)
        self.assertEqual(restored["page"], "library")
        self.assertEqual(restored["revision"], before["revision"] + 1)

    def test_rejected_open_consumes_neither_revision_nor_identity(self):
        reject, opened, view = run("open invalid", "open home", "view 1")
        self.assertEqual(reject, {"error": "DocumentRejected"})
        self.assertEqual(opened, {"opened": 1})
        self.assertEqual(view["revision"], 1)

    def test_old_actions_stay_stale_when_returning_to_same_page(self):
        _, before, _, _, stale, after = run(
            "open home", "view 1", "goto 1 library", "back 1",
            "act 1 1 1 5", "view 1",
        )
        self.assertEqual(stale, {"error": "StaleAction"})
        self.assertEqual(before["actions"][0]["token"]["action"], after["actions"][0]["token"]["action"])
        self.assertEqual(after["revision"], 3)
        self.assertTrue(after["actions"][0]["enabled"])

    def test_tab_tokens_cannot_be_applied_to_another_tab(self):
        _, _, before, reject, after = run(
            "open home", "open home", "view 2", "act 2 1 1 5", "view 2",
        )
        self.assertEqual(reject, {"error": "WrongTab"})
        self.assertEqual(before, after)

    def test_closing_and_reopening_does_not_reuse_tab_identity(self):
        _, _, opened, closed, reject, view = run(
            "open home", "close 1", "open home", "view 1",
            "act 2 1 1 5", "view 2",
        )
        self.assertEqual(opened, {"opened": 2})
        self.assertEqual(closed, {"error": "UnknownTab"})
        self.assertEqual(reject, {"error": "WrongTab"})
        self.assertEqual(view["revision"], 2)

    def test_navigation_does_not_invalidate_unmodified_tab_token(self):
        _, _, _, ok, first, second = run(
            "open home", "open library", "goto 2 checkout",
            "act 1 1 1 5", "view 1", "view 2",
        )
        self.assertEqual(ok, {"ok": True})
        self.assertEqual(first["revision"], 4)
        self.assertEqual(second["revision"], 3)
        self.assertTrue(second["actions"][0]["enabled"])

    def test_successful_action_publishes_once_and_replay_is_stale(self):
        _, ok, stale, view = run(
            "open home", "act 1 1 1 5", "act 1 1 1 5", "view 1",
        )
        self.assertEqual(ok, {"ok": True})
        self.assertEqual(stale, {"error": "StaleAction"})
        self.assertEqual(view["revision"], 2)
        self.assertTrue(all(not action["enabled"] for action in view["actions"]))

    def test_invalid_or_disabled_action_does_not_publish(self):
        _, before, disabled, invalid, after = run(
            "open home", "view 1", "act 1 1 1 6", "act 1 1 1 0", "view 1",
        )
        self.assertEqual(disabled, {"error": "UnavailableAction"})
        self.assertEqual(invalid, {"error": "InvalidAction"})
        self.assertEqual(before, after)

    def test_history_limit_rejects_without_evicting_the_oldest_frame(self):
        commands = ["open home"] + ["goto 1 library"] * 7
        replies = run(*commands, "view 1", "goto 1 checkout", "view 1",
                      *(["back 1"] * 7), "view 1", "back 1")
        self.assertEqual(replies[9], {"error": "HistoryFull"})
        self.assertEqual(replies[8], replies[10])
        self.assertEqual(replies[-2]["page"], "home")
        self.assertEqual(replies[-1], {"error": "NoBack"})

    def test_tab_limit_preserves_open_tabs_and_allows_reusing_closed_slot(self):
        a, b, c, d, overflow, _, reopened, second = run(
            "open home", "open library", "open checkout", "open home",
            "open checkout", "close 1", "open checkout", "view 2",
        )
        self.assertEqual([row["opened"] for row in (a, b, c, d, reopened)], [1, 2, 3, 4, 5])
        self.assertEqual(overflow, {"error": "TooManyTabs"})
        self.assertEqual(second["page"], "library")

    def test_storage_follows_committed_origin_and_fresh_process_is_empty(self):
        replies = run(
            "open home", "store 1 bookmark page-12",
            "goto 1 library", "read 1 bookmark",     # same origin via navigation
            "open home", "read 2 bookmark",         # same origin across tabs
            "goto 1 checkout", "read 1 bookmark",   # different origin
            "store 1 bookmark cart-2", "read 1 bookmark",
            "goto 1 invalid", "read 1 bookmark",    # failed page cannot change origin
            "back 1", "read 1 bookmark",            # restore alpha origin
            "forward 1", "read 1 bookmark",         # restore beta origin
            "read 1 bookmark alpha",                # no caller-selected origin
        )
        self.assertEqual(
            [replies[i] for i in (3, 5, 7, 9, 10, 11, 13, 15, 16)],
            [{"value": "page-12"}, {"value": "page-12"}, {"value": None},
             {"value": "cart-2"}, {"error": "DocumentRejected"}, {"value": "cart-2"},
             {"value": "page-12"}, {"value": "cart-2"}, {"error": "UnexpectedArgument"}],
        )
        self.assertEqual(run("open home", "read 1 bookmark")[1], {"value": None})
        self.assertEqual(run("open checkout", "read 1 bookmark")[1], {"value": None})

    def test_storage_limits_and_overwrite_do_not_mix_origin_buckets(self):
        replies = run(
            "open home", "store 1 abc original",
            "store 1 b x", "store 1 c x", "store 1 d x", "store 1 e x",
            "store 1 abc changed", "store 1 abc " + "x" * 65,
            "store 1 " + "x" * 25 + " x", "read 1 abc",
            "goto 1 checkout", "store 1 e available", "read 1 e",
        )
        self.assertEqual(
            [replies[i] for i in (5, 6, 7, 8, 9, 11, 12)],
            [{"error": "StorageFull"}, {"ok": True}, {"error": "InvalidStorageValue"},
             {"error": "InvalidStorageKey"}, {"value": "changed"},
             {"ok": True}, {"value": "available"}],
        )

    def test_non_fixture_urls_and_trailing_command_data_do_not_mutate(self):
        _, before, bad_fixture, extra, after = run(
            "open home", "view 1", "goto 1 https://example.test/",
            "goto 1 library extra", "view 1",
        )
        self.assertEqual(bad_fixture, {"error": "UnknownFixture"})
        self.assertEqual(extra, {"error": "UnexpectedArgument"})
        self.assertEqual(before, after)


if __name__ == "__main__":
    unittest.main(verbosity=2)
