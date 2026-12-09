import json
from html.parser import HTMLParser
from pathlib import Path
import unittest
from urllib.parse import urljoin, urlsplit


ROOT = Path(__file__).resolve().parent
MANIFEST = json.loads((ROOT / "manifest.json").read_text(encoding="utf-8"))


def origin(url):
    parsed = urlsplit(url)
    return f"{parsed.scheme}://{parsed.netloc}"


class Page(HTMLParser):
    def __init__(self, source):
        super().__init__()
        self.title = ""
        self.links = {}
        self._title = False
        self._link = None
        self._name = ""
        self.feed(source)
        self.close()

    def handle_starttag(self, tag, attrs):
        attrs = dict(attrs)
        if tag == "title":
            self._title = True
        if tag == "a":
            self._link = attrs["href"]
            self._name = ""

    def handle_endtag(self, tag):
        if tag == "title":
            self._title = False
        if tag == "a" and self._link is not None:
            if self._name in self.links:
                raise ValueError(f"duplicate anchor label {self._name}")
            self.links[self._name] = self._link
            self._link = None

    def handle_data(self, data):
        if self._title:
            self.title += data
        if self._link is not None:
            self._name += data


class CorpusTests(unittest.TestCase):
    def setUp(self):
        self.routes = {route["url"]: route for route in MANIFEST["routes"]}
        self.pages = {
            url: Page((ROOT / item["body"]).read_text(encoding="utf-8"))
            for url, item in self.routes.items() if item["body"] is not None
        }

    def test_fixture_safe_defaults(self):
        policy = MANIFEST["policy"]
        self.assertEqual(MANIFEST["schema"], 1)
        self.assertEqual(policy["transport"], "fixture-only")
        self.assertEqual(policy["unmapped_request"], "reject-without-io")
        self.assertIs(policy["live_network"], False)
        self.assertEqual(policy["credentials"], "disabled")
        self.assertEqual(policy["session_namespace"], ["session_id", "origin"])
        self.assertEqual(MANIFEST["every_case"]["external_io_operations"], 0)
        self.assertEqual(MANIFEST["every_case"]["credential_provider_calls"], 0)
        self.assertEqual(set(MANIFEST["every_case"]["request_header_names_absent"]),
                         {"Authorization", "Proxy-Authorization", "Cookie"})
        self.assertEqual(set(policy["allowlisted_origins"]), {"https://alpha.test", "https://beta.test"})
        self.assertEqual({origin(url) for url in self.routes}, set(policy["allowlisted_origins"]))

    def test_routes_are_closed(self):
        self.assertEqual(len(self.routes), len(MANIFEST["routes"]))
        for url, route in self.routes.items():
            with self.subTest(url=url):
                if route["status"] == 200:
                    path = (ROOT / route["body"]).resolve()
                    self.assertTrue(path.is_relative_to(ROOT / "pages"))
                    self.assertEqual(route["headers"]["Content-Type"], "text/html; charset=utf-8")
                    for href in self.pages[url].links.values():
                        self.assertIn(urljoin(url, href), self.routes)
                else:
                    self.assertEqual(route["status"], 302)
                    self.assertIsNone(route["body"])
                    target = urljoin(url, route["headers"]["Location"])
                    self.assertEqual(origin(target), origin(url))
                    self.assertEqual(self.routes[target]["status"], 200)

    def test_assertions_match_responses(self):
        for case in MANIFEST["cases"]:
            with self.subTest(case=case["id"]):
                start = case["start"]
                url = urljoin(start, self.pages[start].links[case["follow_link_named"]])
                requests = [url]
                if self.routes[url]["status"] == 302:
                    url = urljoin(url, self.routes[url]["headers"]["Location"])
                    requests.append(url)
                exp = case["expected"]
                self.assertEqual(exp["navigation_requests"], requests)
                self.assertEqual(exp["active_url"], url)
                self.assertEqual(exp["origin"], origin(url))
                self.assertEqual(exp["title"], self.pages[url].title)
                self.assertEqual(exp["history_entries_added"], 1)

    def test_markers_distinguish_origins_and_sessions(self):
        by_id = {case["id"]: case for case in MANIFEST["cases"]}
        cross = by_id["cross-origin-then-return"]
        seeded = cross["seed_synthetic_state"][cross["session"]]
        landed, back = cross["expected"], cross["after_back"]
        self.assertEqual(back["active_url"], cross["start"])
        self.assertNotEqual(landed["origin"], back["origin"])
        self.assertEqual(landed["visible_session_marker"], seeded[landed["origin"]]["marker"])
        self.assertEqual(back["visible_session_marker"], seeded[back["origin"]]["marker"])
        self.assertNotEqual(landed["visible_session_marker"], back["visible_session_marker"])
        separate = by_id["same-origin-different-sessions"]
        target_origin = separate["expected"]["origin"]
        seeds = separate["seed_synthetic_state"]
        self.assertEqual(separate["expected"]["visible_session_marker"],
                         seeds[separate["session"]][target_origin]["marker"])
        self.assertNotEqual(seeds["session-a"][target_origin]["marker"],
                            seeds["session-b"][target_origin]["marker"])


if __name__ == "__main__":
    unittest.main()
