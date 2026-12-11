from dataclasses import replace
from hashlib import sha256
from http.server import HTTPServer
import io
import json
from pathlib import Path
import tempfile
from threading import Thread
import unittest
from urllib.request import ProxyHandler, build_opener

from archive_responses import Archive
from read_archive import Pin, Refused, read_entity
from test_archive_responses import Handler


class ReaderProof(unittest.TestCase):
    def test_loopback_capture_and_local_replay_after_shutdown(self):
        body = b"p{color:red}"
        with tempfile.TemporaryDirectory() as base:
            root = Path(base) / "original"
            with HTTPServer(("127.0.0.1", 0), Handler) as server:
                worker = Thread(target=server.serve_forever)
                worker.start()
                try:
                    url = "http://127.0.0.1:" + str(server.server_port) + "/site.css"
                    pin = Pin(url, 200, "text/css", sha256(body).hexdigest(), len(body))
                    archive = Archive(root, {url})
                    opener = build_opener(ProxyHandler({}))
                    with opener.open(url, timeout=2) as stream:
                        archive.add(url, status=stream.code, mime=stream.headers["Content-Type"], stream=stream,
                                    declared_decoded_size=int(stream.headers["Content-Length"]))
                    archive.finish()
                finally:
                    server.shutdown()
                    worker.join()
            self.assertEqual(read_entity(root, pin), body)
            for field in [dict(url=url + "-x"), dict(status=404), dict(mime="application/javascript"),
                          dict(sha256="0" * 64), dict(bytes=1)]:
                with self.assertRaisesRegex(Refused, "Unrecorded|ReceiptMismatch"):
                    read_entity(root, replace(pin, **field))
            with self.assertRaisesRegex(Refused, "InvalidPin"):
                read_entity(root, pin, max_body=1)

    def test_unavailable_and_same_length_corruption(self):
        with tempfile.TemporaryDirectory() as base:
            root = Path(base) / "original"
            one = "http://127.0.0.1/one"
            two = "http://127.0.0.1/two"
            archive = Archive(root, {one, two})
            archive.add(one, status=200, mime="text/css", stream=None)
            archive.add(two, status=200, mime="text/css", stream=io.BytesIO(b"yes"))
            archive.finish()
            digest = sha256(b"yes").hexdigest()
            missing = Pin(one, 200, "text/css", digest, 3)
            with self.assertRaisesRegex(Refused, "Unavailable"):
                read_entity(root, missing)
            (root / "bodies" / digest).write_bytes(b"bad")
            with self.assertRaisesRegex(Refused, "BodyMismatch"):
                read_entity(root, replace(missing, url=two))

    def test_ignored_manifest_path_and_symlink_refusal(self):
        with tempfile.TemporaryDirectory() as base:
            root = Path(base) / "original"
            url = "http://127.0.0.1/one"
            digest = sha256(b"yes").hexdigest()
            pin = Pin(url, 200, "text/css", digest, 3)
            archive = Archive(root, {url})
            archive.add(url, status=200, mime="text/css", stream=io.BytesIO(b"yes"))
            manifest = archive.finish()
            original = manifest.read_bytes()
            data = json.loads(original)
            data["responses"][0]["path"] = "../other"
            manifest.write_text(json.dumps(data))
            with self.assertRaisesRegex(Refused, "ReceiptMismatch"):
                read_entity(root, pin)
            manifest.write_bytes(original)
            body = root / "bodies" / digest
            other = Path(base) / "other"
            body.rename(other)
            body.symlink_to(other)
            with self.assertRaisesRegex(Refused, "ArchiveFileUnavailable"):
                read_entity(root, pin)
