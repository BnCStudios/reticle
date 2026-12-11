"""Bounded, opt-in archive sink; it never makes a request or reads credentials."""
from dataclasses import asdict, dataclass
from hashlib import sha256
import json
from pathlib import Path
from tempfile import NamedTemporaryFile
from typing import BinaryIO
from urllib.parse import urlsplit


@dataclass(frozen=True)
class Receipt:
    url: str
    status: int | None
    mime: str | None
    state: str
    sha256: str | None = None
    bytes: int | None = None
    path: str | None = None


class Archive:
    """One new directory per capture. Feed only a streaming, decoded body.

    Allowlist is exact, never prefix-based. Authentication, cookies, arbitrary
    response headers and unlisted URLs are not written. A captured body is the
    decoded response entity, not compressed transfer bytes. Selection policy
    should provide a public/synthetic allowlist before arming the capture.
    """
    def __init__(self, directory: Path, urls: set[str], *,
                 max_body: int = 1 << 20, max_total: int = 8 << 20,
                 max_receipts: int = 256) -> None:
        if max_body <= 0 or max_total <= 0 or max_receipts <= 0:
            raise ValueError("Archive limits must be positive")
        for url in urls:
            parsed = urlsplit(url)
            if (len(url) > 2048 or not url.isascii() or
                any(ord(c) <= 32 or ord(c) == 127 for c in url) or
                parsed.scheme not in ("http", "https") or not parsed.hostname or
                parsed.username is not None or parsed.password is not None or
                parsed.query or parsed.fragment):
                raise ValueError("Allowlist requires plain absolute URLs without credentials, query or fragment")
        directory.mkdir(mode=0o700, parents=False)
        self.directory = directory
        self.blobs = directory / "bodies"
        self.blobs.mkdir(mode=0o700)
        self.urls = frozenset(urls)
        self.max_body = max_body
        self.max_total = max_total
        self.max_receipts = max_receipts
        self.used = 0
        self.records: list[Receipt] = []
        self.finalized = False
        self.truncated = False

    def add(self, url: str, *, status: int | None, mime: str | None,
            stream: BinaryIO | None, declared_decoded_size: int | None = None) -> None:
        if self.finalized:
            raise RuntimeError("Archive has been finalized")
        if url not in self.urls:
            return
        if len(self.records) == self.max_receipts:
            self.truncated = True
            return
        if status is not None and (type(status) is not int or not 100 <= status <= 599):
            raise ValueError("Invalid HTTP status")
        if mime is not None and (len(mime) > 256 or any(ord(c) < 32 or ord(c) >= 127 for c in mime)):
            raise ValueError("Invalid MIME value")
        if declared_decoded_size is not None and (type(declared_decoded_size) is not int or declared_decoded_size < 0):
            raise ValueError("Invalid declared decoded size")
        if stream is None or status is None:
            self.records.append(Receipt(url, status, mime, "unavailable"))
            return
        limit = min(self.max_body, self.max_total - self.used)
        digest = sha256()
        size = 0
        with NamedTemporaryFile(dir=self.blobs, delete=False) as out:
            temp = Path(out.name)
            try:
                while True:
                    amount = min(64 << 10, limit + 1 - size)
                    try:
                        part = stream.read(amount)
                    except (OSError, EOFError):
                        self.records.append(Receipt(url, status, mime, "unavailable_read_error"))
                        return
                    if not isinstance(part, bytes) or len(part) > amount:
                        self.records.append(Receipt(url, status, mime, "unavailable_stream_contract"))
                        return
                    if not part:
                        break
                    size += len(part)
                    if size > limit:
                        state = "unavailable_body_limit" if limit == self.max_body else "unavailable_total_limit"
                        self.records.append(Receipt(url, status, mime, state))
                        return
                    digest.update(part)
                    out.write(part)
                if declared_decoded_size is not None and declared_decoded_size != size:
                    self.records.append(Receipt(url, status, mime, "unavailable_length_mismatch"))
                    return
                value = digest.hexdigest()
                name = self.blobs / value
                if not name.exists():
                    out.flush()
                    temp.replace(name)
                    self.used += size
                self.records.append(Receipt(url, status, mime, "captured", value, size, "bodies/" + value))
            finally:
                temp.unlink(missing_ok=True)

    def finish(self) -> Path:
        if self.finalized:
            raise RuntimeError("Archive has been finalized")
        # Sort complete canonical receipt strings, not timing/completion order.
        records = sorted((asdict(r) for r in self.records), key=lambda r: json.dumps(r, sort_keys=True))
        manifest = self.directory / "manifest.json"
        raw = (json.dumps({"schema": 1, "body_representation": "decoded_http_entity",
                           "max_body": self.max_body, "max_total": self.max_total,
                           "max_receipts": self.max_receipts, "stored_bytes": self.used,
                           "receipt_limit_reached": self.truncated, "responses": records},
                          sort_keys=True, indent=2) + "\n").encode("ascii")
        with NamedTemporaryFile(dir=self.directory, delete=False) as out:
            temp = Path(out.name)
            try:
                out.write(raw)
                out.flush()
                temp.replace(manifest)
            finally:
                temp.unlink(missing_ok=True)
        self.finalized = True
        return manifest
