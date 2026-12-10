"""Strict verifier for only the native, bounded RGB tile transport.

Hook this into the existing generated-SVG validator; do not replace the
legacy tag, attribute, fragment-only external-reference or document checks.
"""
import base64
import re
import struct
import zlib

SVG = "{http://www.w3.org/2000/svg}"
PREFIX = "data:image/png;base64,"
FIELDS = {"data-kind", "x", "y", "width", "height", "href"}
MAX_DECODED = 8 + 25 + 12 + (4096 * 3 + 128 + 11) + 12
MAX_B64 = ((MAX_DECODED + 2) // 3) * 4


def verify_tile(element, viewport):
    """Return validated bytes for exactly one native SVG image leaf, else raise."""
    if (element.tag != SVG + "image" or
            set(element.attrib) != FIELDS or len(element) != 0 or
            (element.text and element.text.strip()) or
            element.get("data-kind") != "native-wide-gamut-raster"):
        raise ValueError("UnexpectedNativeTile")
    sizes = [element.get(name) for name in ("x", "y", "width", "height")]
    if any(not re.fullmatch(r"0|[1-9][0-9]{0,3}", x) for x in sizes):
        raise ValueError("InvalidNativeTileGeometry")
    x, y, w, h = map(int, sizes)
    if not (0 < w <= 128 and 0 < h <= 128 and w * h <= 4096 and
            x + w <= viewport[0] and y + h <= viewport[1]):
        raise ValueError("NativeTileLimit")
    url = element.get("href")
    if not url.startswith(PREFIX) or len(url) > len(PREFIX) + MAX_B64:
        raise ValueError("InvalidNativeTileData")
    encoded = url[len(PREFIX):]
    try:
        data = base64.b64decode(encoded, validate=True)
    except (ValueError, UnicodeError) as exc:
        raise ValueError("InvalidNativeTileData") from exc
    if (len(data) > MAX_DECODED or
            base64.b64encode(data).decode("ascii") != encoded):
        raise ValueError("NoncanonicalNativeTileData")
    verify_rgb_png(data, w, h)
    return data


def verify_rgb_png(data, w, h):
    """Require precisely the writer's canonical three-chunk device RGB PNG."""
    if not (0 < w <= 128 and 0 < h <= 128 and w * h <= 4096):
        raise ValueError("NativeTileLimit")
    if data[:8] != b"\x89PNG\r\n\x1a\n":
        raise ValueError("InvalidNativeTilePng")
    at = 8
    expected_bytes = (3 * w + 1) * h
    for label, size in ((b"IHDR", 13), (b"IDAT", expected_bytes + 11), (b"IEND", 0)):
        end = at + 12 + size
        if (end > len(data) or data[at:at+4] != struct.pack(">I", size) or
                data[at+4:at+8] != label):
            raise ValueError("InvalidNativeTileChunk")
        if struct.pack(">I", zlib.crc32(data[at+4:end-4])) != data[end-4:end]:
            raise ValueError("InvalidNativeTileCrc")
        payload = data[at+8:end-4]
        if label == b"IHDR" and payload != struct.pack(">IIBBBBB", w, h, 8, 2, 0, 0, 0):
            raise ValueError("InvalidNativeTileIhdr")
        if label == b"IDAT":
            # Canonical zlib/DEFLATE stored final block. There is no
            # decompressor, back-reference or unbounded expansion here.
            if (payload[:3] != b"\x78\x01\x01" or
                    payload[3:7] != struct.pack("<HH", expected_bytes, expected_bytes ^ 0xffff)):
                raise ValueError("InvalidNativeTileDeflate")
            raw = payload[7:-4]
            if (payload[-4:] != struct.pack(">I", zlib.adler32(raw)) or
                    any(raw[i] for i in range(0, expected_bytes, 3 * w + 1))):
                raise ValueError("InvalidNativeTileScanline")
        at = end
    if at != len(data):
        raise ValueError("TrailingNativeTileData")

def project_verified_tiles(root, viewport):
    """Make the old validator see inert geometry for already verified tiles.

    Mutation applies only to a parsed validation copy; raster input remains
    the original SVG. Other node tags, attributes and references still go
    through the generic validator byte-for-byte in the unmodified case.
    """
    direct = set(root)
    parent = {child: node for node in root.iter() for child in node}
    count = pixels = 0
    for node in root.iter():
        if node.tag != SVG + "image":
            continue
        scope = parent.get(node)
        if (scope is None or scope not in direct or scope.tag != SVG+"g" or
                scope.attrib != {"clip-path":"url(#viewport)"}):
            raise ValueError("UnexpectedNativeTileScope")
        verify_tile(node, viewport)
        count += 1
        pixels += int(node.get("width")) * int(node.get("height"))
        if count > 8 or pixels > 16384:
            raise ValueError("NativeTileFrameBudget")
        node.tag = SVG + "rect"
        del node.attrib["href"]
    return count
