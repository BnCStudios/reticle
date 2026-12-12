#!/usr/bin/env python3
"""Classify the first evidenced divergence of the linked, scripts-off archive gate.

This is a read-only adapter for existing replay receipts. It does not run a
browser, create corpus credit, or mark an unobserved stage as passed. The
release receipt must come from the Git revision named by the caller.
"""
import argparse
from collections import Counter
import hashlib
import json
from pathlib import Path
import re
import sys

OID = re.compile(r"[0-9a-f]{40}")
SHA = re.compile(r"[0-9a-f]{64}")
NATIVE_ERROR = re.compile(r"^zig-styled-browser: ([A-Za-z][A-Za-z0-9_]{0,79})$", re.M)
CSS_STAGE = re.compile(
    r"^CSS admission (?:did not certify the frame: |refused: (?:normalized rule ([0-9]{1,10}), byte ([0-9]{1,10}): )?)"
    r"([A-Za-z][A-Za-z0-9_]{0,79})$", re.M)
MAX_RECEIPT_BYTES = 4 * 1024 * 1024


def require(ok, error):
    if not ok:
        raise ValueError(error)


def digest(blob):
    return hashlib.sha256(blob).hexdigest()


def integer(obj, name, minimum=0):
    n = obj.get(name)
    require(type(n) is int and n >= minimum, f"invalid {name}")
    return n


def object_json(raw):
    require(len(raw) <= MAX_RECEIPT_BYTES, "receipt too large")
    item = json.loads(raw)
    require(isinstance(item, dict), "receipt must be an object")
    return item


def by_url(rows):
    require(isinstance(rows, list) and rows, "missing archive cases")
    mapped = {}
    for row in rows:
        require(isinstance(row, dict), "invalid archive row")
        url = row.get("url")
        require(isinstance(url, str) and url.startswith("https://") and url not in mapped, "invalid or duplicate archive URL")
        mapped[url] = row
    return mapped


def submission_error(native):
    log = native.get("stderr") or ""
    require(isinstance(log, str), "invalid native stderr")
    final = NATIVE_ERROR.findall(log)
    require(len(final) <= 1, "ambiguous native error")
    # The top-level CLI error may wrap the stylesheet parser/admission reason.
    styles = CSS_STAGE.findall(log)
    require(len(styles) <= 1, "ambiguous CSS admission error")
    diagnostic = None
    if styles:
        ordinal, offset, reason = styles[0]
        diagnostic = {"stage": "css_admission", "reason": reason}
        if ordinal:
            diagnostic.update(normalized_rule=int(ordinal), byte_offset=int(offset))
    return final[0] if final else None, diagnostic


def checked_snapshot(native):
    require(all(isinstance(native.get(k), str) and SHA.fullmatch(native[k])
                for k in ("png_sha256", "rgb_sha256")), "unsealed native snapshot")
    integer(native, "actions")


def first_request_delta(native, reference):
    left, right = native.get("requests"), reference.get("requests")
    for routes in (left, right):
        require(isinstance(routes, list) and routes and len(routes) <= 4096
                and all(isinstance(r, str) and r.startswith("/") for r in routes),
                "invalid linked request trace")
    for n in range(max(len(left), len(right))):
        a = left[n] if n < len(left) else None
        b = right[n] if n < len(right) else None
        if a != b:
            return {"index": n, "native": a, "chromium": b}
    return None


def profile_pair(link, chrome_hash, occurrence_count):
    ref = link.get("chromium")
    # An unavailable or differently configured reference can't be a parity result.
    require(isinstance(ref, dict) and ref.get("executable_sha256") == chrome_hash
            and ref.get("scripts_enabled") is False and ref.get("network_mode") == "offline"
            and isinstance(ref.get("png_sha256"), str) and SHA.fullmatch(ref["png_sha256"]),
            "missing or wrong Chromium reference")
    responses = link.get("css_response_sha256")
    require(isinstance(responses, dict)
            and (0 < len(responses) <= occurrence_count if occurrence_count else not responses)
            and all(isinstance(url, str) and url.startswith("https://")
                    and isinstance(x, str) and SHA.fullmatch(x) for url, x in responses.items()),
            "missing CSS byte provenance")


def checked_font_refusal(raw, visual, row, renderer, reference):
    """Bind a distinct replay profile without importing any pass credit."""
    report = object_json(raw)
    require(type(report.get("schema")) is int and report["schema"] == 1
            and report.get("url") == row["url"] and report.get("renderer_sha256") == renderer,
            "supplement profile identity differs")
    require(report.get("scope") == ("Exact archived HTML, CSS, and pinned downloadable fonts; "
                                    "no site script execution; other network requests unserved."),
            "supplement scope differs")
    require(report.get("resources") == {**row["linked_replay"]["css_response_sha256"],
                                       row["url"]: row["main_html_sha256"]},
            "supplement HTML or stylesheet provenance differs")
    font_rows = report.get("pinned_font_assets")
    require(isinstance(font_rows, list) and 0 < len(font_rows) <= 64, "invalid supplement font count")
    seen = set()
    for font in font_rows:
        url = font.get("url")
        require(isinstance(url, str) and url.startswith("https://") and url not in seen,
                "invalid or duplicate supplement font route")
        seen.add(url)
        require(all(isinstance(font.get(k), str) and SHA.fullmatch(font[k])
                    for k in ("original_sha256", "decoded_sha256")), "supplement font is not sealed")
    evidence = report.get("local_reference_evidence_sha256")
    ref = report.get("chromium") or {}
    require(isinstance(evidence, str) and SHA.fullmatch(evidence)
            and ref.get("sha256") == reference and isinstance(ref.get("png_sha256"), str)
            and SHA.fullmatch(ref["png_sha256"]), "missing Chromium supplement provenance")
    native = report["native"]
    requests = native.get("requests")
    require(isinstance(requests, list) and requests and all(isinstance(r, str) for r in requests)
            and requests == row["linked_replay"]["native"].get("requests"),
            "supplement native request sequence differs")
    require(native.get("status") == "rejected" and integer(native, "exit") > 0
            and integer(native, "stdout_bytes") == 0,
            "supplement does not record an atomic refusal")
    line = NATIVE_ERROR.search(native.get("stderr") or "")
    require(line is not None and line.group(0) == visual.get("linked_reason"),
            "supplement native error disagrees with visual receipt")
    return {"profile": "pinned_font_enriched_refusal", "engine_error": line.group(1),
            "font_routes": len(seen), "response_routes": len(report["resources"]),
            "receipt_sha256": digest(raw), "native_stdout_bytes": 0,
            "compared_pixels": False}


def compile_trace(revision, release_raw, replay_raw, visual_raw, font_supplement_raw=None):
    require(isinstance(revision, str) and OID.fullmatch(revision), "require a full Git revision")
    release, replay, visual = map(object_json, (release_raw, replay_raw, visual_raw))
    evidence = release["evidence_sha256"]
    product = release["product"]
    for name, raw in (("ten.json", replay_raw), ("visual.json", visual_raw)):
        require(evidence.get(name) == digest(raw), f"release receipt does not bind {name}")
    if font_supplement_raw is not None:
        require(digest(font_supplement_raw) == evidence.get("font-site.json") == visual.get("font_receipt_sha256"),
                "font supplement not bound by both receipts")
    require(visual.get("input_receipt_sha256") == digest(replay_raw), "visual input does not bind replay")
    renderer = product["renderer_sha256"]
    reference = replay["chromium_sha256"]
    require(SHA.fullmatch(renderer) and SHA.fullmatch(reference)
            and replay.get("renderer_sha256") == visual.get("renderer_sha256") == renderer,
            "renderer or Chromium identity mismatch")
    require(type(replay.get("schema")) is int and replay.get("schema") == 1, "unsupported replay schema")
    viewport = replay.get("reference_viewport")
    require(isinstance(viewport, list) and len(viewport) == 2 and all(type(n) is int and n > 0 for n in viewport)
            and visual.get("viewport") == viewport, "viewport mismatch")
    require(isinstance(replay.get("original_document_manifest_sha256"), str)
            and SHA.fullmatch(replay["original_document_manifest_sha256"]), "missing exact document manifest")

    native_rows = by_url(replay["results"])
    visual_rows = by_url(visual["results"])
    require(native_rows.keys() == visual_rows.keys(), "visual and replay site sets differ")
    frontiers = []
    seen_complete = seen_nonblank = seen_aux = 0
    for url, row in native_rows.items():
        value = visual_rows[url]
        total, pinned = integer(row, "stylesheet_occurrences"), integer(row, "exact_occurrences")
        require(pinned <= total and value.get("exact_linked_replay") is (total == pinned),
                "stylesheet inventory disagrees across receipts")
        document = row.get("main_html_sha256")
        require(isinstance(document, str) and SHA.fullmatch(document), "missing source document identity")
        link = row["linked_replay"]
        result = {"url": url, "html_sha256": document, "stylesheets": {"expected": total, "pinned": pinned}}
        if pinned != total:
            require(link.get("status") == "not_run_incomplete_pins", "incomplete stylesheet row claims execution")
            result.update(first_evidenced_blocker="missing_stylesheet_pins", next_stage="recover_exact_css", compared_pixels=False)
        else:
            seen_complete += 1
            profile_pair(link, reference, pinned)
            native = link["native"]
            delta = first_request_delta(native, link["chromium"])
            result["same_linked_requests"] = delta is None
            if delta:
                result["first_linked_request_delta"] = delta
            state = native["status"]
            require(value.get("native") == state, "visual native status differs from linked replay")
            size = integer(native, "stdout_bytes")
            code = integer(native, "exit")
            if state == "rejected":
                require(code != 0 and size == 0, "rejected output was published or process succeeded")
                reason, diagnostic = submission_error(native)
                result.update(first_evidenced_blocker="native_refusal", next_stage="investigate_native_refusal",
                              engine_error=reason, compared_pixels=False)
                if diagnostic:
                    result["native_diagnostic"] = diagnostic
            elif state == "flat_no_content":
                require(code == 0 and size > 0, "flat render did not produce a snapshot")
                checked_snapshot(native)
                result.update(first_evidenced_blocker="flat_snapshot", next_stage="verify_required_content", compared_pixels=False)
            elif state == "rendered_nonblank":
                require(code == 0 and size > 0, "nonblank render did not produce a snapshot")
                checked_snapshot(native)
                seen_nonblank += 1
                comp = value.get("comparison") or {}
                diff = integer(comp, "difference_pixels")
                require(diff == integer(link, "rgb_difference_pixels"), "pixel difference disagrees across receipts")
                pixels = integer(comp, "pixel_count", 1)
                require(diff <= pixels == viewport[0] * viewport[1] and comp.get("nonflat_native") is True,
                        "invalid authored pixel comparison")
                result.update(compared_pixels=True, different_pixels=diff, total_pixels=pixels)
                if delta:
                    result.update(first_evidenced_blocker="linked_request_delta",
                                  next_stage="investigate_linked_request_delta")
                else:
                    result.update(first_evidenced_blocker="first_frame_pixel_delta" if diff else None,
                                  next_stage="investigate_pixel_delta" if diff else "scripted_journey_not_tested")
            else:
                raise ValueError(f"unsupported linked native state: {state}")
        if value.get("font_enriched") is True:  # Do not silently replace the primary profile.
            aux = value.get("linked_reason")
            require(isinstance(aux, str) and aux, "supplemental diagnostic was not recorded")
            diagnostic = NATIVE_ERROR.fullmatch(aux)
            result["separate_font_supplement_error"] = diagnostic.group(1) if diagnostic else None
            if font_supplement_raw is not None:
                require(pinned == total, "supplement requires an exact replay row")
                result["font_supplement"] = checked_font_refusal(font_supplement_raw, value, row, renderer, reference)
                seen_aux += 1
        result["interactive_journey"] = "not_run_by_static_profile"
        frontiers.append(result)
    require(seen_complete == integer(replay, "complete_linked_sites")
            and seen_nonblank == integer(replay, "nonblank_linked_frames")
            == integer(visual, "native_nonblank_count") == integer(product, "original_first_frames"),
            "first-frame counts are inconsistent")
    require(len(frontiers) == integer(visual, "pinned_total") == integer(product, "original_total"),
            "total archive counts are inconsistent")
    require(font_supplement_raw is None or seen_aux == 1, "font supplement needs exactly one enriched row")
    return {"schema": 2 if font_supplement_raw is not None else 1, "profile": "pinned_offline_linked_scripts_off",
            "git_revision_from_caller": revision, "release_receipt_sha256": digest(release_raw),
            "renderer_sha256": renderer, "chromium_sha256": reference, "viewport": viewport,
            "manifest_sha256": replay["original_document_manifest_sha256"],
            "total_originals": len(frontiers), "exact_linked_replayed": seen_complete,
            "native_nonblank": seen_nonblank, "full_journeys_tested": 0,
            "blockers": dict(Counter(x["first_evidenced_blocker"] or "static_frame_exact" for x in frontiers)),
            "frontiers": frontiers}


def read(path):
    with path.open("rb") as handle:
        return handle.read(MAX_RECEIPT_BYTES + 1)


def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("--revision", required=True)
    for label in ("release", "replay", "visual"):
        p.add_argument("--" + label, required=True, type=Path)
    p.add_argument("--font-supplement", type=Path)
    args = p.parse_args()
    try:
        score = compile_trace(args.revision, read(args.release), read(args.replay), read(args.visual),
                              read(args.font_supplement) if args.font_supplement else None)
    except (OSError, ValueError, KeyError, AttributeError, TypeError) as err:
        print(f"archive trace not verified: {err}", file=sys.stderr)
        return 1
    print(json.dumps(score, indent=2, sort_keys=True))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
