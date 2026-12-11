"""Read only an independently pinned, decoded entity from a local archive.

No network fallback. A manifest describes a capture but is not itself authority
for a future replay. This module is intentionally Linux/POSIX, like the cloud
capture runner used for the project.
"""
from dataclasses import dataclass
from hashlib import sha256
import json
import os
from pathlib import Path
import re
import stat


class Refused(ValueError):
    """The local capture does not establish an eligible replay body."""


@dataclass(frozen=True)
class Pin:
    url: str
    status: int
    mime: str
    sha256: str
    bytes: int


def _read_regular(directory: int, name: str, limit: int) -> bytes:
    fd = os.open(name, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK, dir_fd=directory)
    with os.fdopen(fd, "rb") as stream:
        entry = os.fstat(stream.fileno())
        if not stat.S_ISREG(entry.st_mode):
            raise Refused("NotRegular")
        if entry.st_size > limit:
            raise Refused("SizeLimit")
        data = stream.read(limit + 1)
    if len(data) > limit:
        raise Refused("SizeLimit")
    return data


def _strict_object(items):
    result = {}
    for key, value in items:
        if key in result:
            raise Refused("InvalidManifest")
        result[key] = value
    return result


def read_entity(directory: Path, pin: Pin, *, max_body: int = 1 << 20) -> bytes:
    """Return exactly the bytes named by a separately obtained caller pin."""
    if (type(pin.status) is not int or not 100 <= pin.status <= 599 or
        type(pin.bytes) is not int or not 0 <= pin.bytes <= max_body or
        not re.fullmatch(r"[0-9a-f]{64}", pin.sha256)):
        raise Refused("InvalidPin")
    try:
        root = os.open(directory, os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW)
        try:
            manifest = _read_regular(root, "manifest.json", 1 << 20)
            try:
                doc = json.loads(manifest, object_pairs_hook=_strict_object)
            except (ValueError, RecursionError) as error:
                raise Refused("InvalidManifest") from error
            if (not isinstance(doc, dict) or doc.get("schema") != 1 or
                doc.get("body_representation") != "decoded_http_entity" or
                not isinstance(doc.get("responses"), list) or len(doc["responses"]) > 1024):
                raise Refused("InvalidManifest")
            rows = [row for row in doc["responses"] if isinstance(row, dict) and row.get("url") == pin.url]
            if not rows:
                raise Refused("Unrecorded")
            captured = [row for row in rows if row.get("state") == "captured"]
            if not captured:
                raise Refused("Unavailable")
            canonical = "bodies/" + pin.sha256
            # No path supplied by the capture manifest is ever opened.
            if not any(type(row.get("status")) is int and row["status"] == pin.status and
                       row.get("mime") == pin.mime and row.get("sha256") == pin.sha256 and
                       type(row.get("bytes")) is int and row["bytes"] == pin.bytes and
                       row.get("path") == canonical for row in captured):
                raise Refused("ReceiptMismatch")
            body_dir = os.open("bodies", os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW, dir_fd=root)
            try:
                raw = _read_regular(body_dir, pin.sha256, pin.bytes)
            finally:
                os.close(body_dir)
        finally:
            os.close(root)
    except OSError as error:
        raise Refused("ArchiveFileUnavailable") from error
    if len(raw) != pin.bytes or sha256(raw).hexdigest() != pin.sha256:
        raise Refused("BodyMismatch")
    return raw
