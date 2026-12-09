#!/usr/bin/env python3
import argparse
import concurrent.futures
import json
from pathlib import Path
import socket
import subprocess
import unittest


class FetchFrame(unittest.TestCase):
    client: str
    engine: str

    def request(self, response):
        def serve(listener):
            with listener.accept()[0] as peer:
                peer.settimeout(3)
                received = bytearray()
                while b"\r\n\r\n" not in received and len(received) < 8192:
                    chunk = peer.recv(1024)
                    if not chunk:
                        break
                    received.extend(chunk)
                peer.sendall(response)
                return bytes(received).split(b"\r\n", 1)[0]

        with socket.socket(socket.AF_INET, socket.SOCK_STREAM) as listener:
            listener.bind(("127.0.0.1", 0))
            listener.listen(1)
            listener.settimeout(4)
            with concurrent.futures.ThreadPoolExecutor(max_workers=1) as pool:
                server = pool.submit(serve, listener)
                result = subprocess.run([self.client, str(listener.getsockname()[1])],
                                        capture_output=True, timeout=5)
                self.assertEqual(server.result(timeout=5), b"GET /fixture HTTP/1.1")
        return result

    def test_real_loopback_response_drives_named_action_observation(self):
        html = b"<main><h1>Woodshop</h1><button>Book afternoon</button><button disabled>Waitlist</button></main>"
        resp = (b"HTTP/1.1 200 OK\r\nContent-Type: text/html; charset=utf-8\r\nConnection: close\r\nContent-Length: "
                + str(len(html)).encode() + b"\r\n\r\n" + html)
        fetched = self.request(resp)
        self.assertEqual(fetched.returncode, 0, fetched.stderr)
        self.assertEqual(fetched.stdout, html)
        projected = subprocess.run([self.engine, "snapshot"], input=fetched.stdout,
                                   capture_output=True, timeout=5)
        self.assertEqual(projected.returncode, 0, projected.stderr)
        frame = json.loads(projected.stdout)
        self.assertEqual((frame["schema"], frame["generation"]), (1, 1))
        self.assertIn("Woodshop", [n["text"] for n in frame["nodes"]])
        actions = [n for n in frame["nodes"] if n["action"] is not None]
        self.assertEqual([(a["text"], a["disabled"]) for a in actions],
                         [("Book afternoon", False), ("Waitlist", True)])
        self.assertNotEqual(actions[0]["action"], actions[1]["action"])

    def test_unaccepted_status_cannot_leak_partial_markup_to_engine(self):
        response = (b"HTTP/1.1 302 Found\r\nLocation: /second\r\nContent-Length: 0\r\n"
                    b"Connection: close\r\n\r\n")
        fetched = self.request(response)
        self.assertNotEqual(fetched.returncode, 0)
        self.assertEqual(fetched.stdout, b"")


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("--client", type=Path, required=True)
    parser.add_argument("--engine", type=Path, required=True)
    args = parser.parse_args()
    FetchFrame.client = str(args.client.resolve(strict=True))
    FetchFrame.engine = str(args.engine.resolve(strict=True))
    unittest.main(argv=[__file__], verbosity=2)
