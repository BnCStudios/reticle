#!/usr/bin/env python3
"""Run original, local HTML fixtures through real native CLI entry points."""
from __future__ import annotations

import argparse
import json
from pathlib import Path
import socket
import subprocess
import sys
import threading
import xml.etree.ElementTree as ET

SVG = '{http://www.w3.org/2000/svg}'
RECT = ('x', 'y', 'width', 'height')


def require(condition, detail):
    if not condition:
        raise ValueError(detail)


def invoke(binary, argument, document=b''):
    return subprocess.run([str(binary.resolve()), argument], input=document,
                          capture_output=True, timeout=5, check=False)


def payload(result):
    require(result.returncode == 0, result.stderr.decode(errors='replace'))
    require(not result.stderr, 'success emitted diagnostics')
    require(len(result.stdout) <= 4_000_000, 'unexpected output size')
    return json.loads(result.stdout)


def reject(result, diagnostic):
    require(result.returncode == 1, f'expected rejection, got {result.returncode}')
    require(not result.stdout, 'rejection emitted a partial snapshot')
    require(diagnostic in result.stderr, f'wrong diagnostic: {result.stderr[:200]!r}')


def enabled_names(nodes):
    return [n['text'] for n in nodes if n['action'] is not None and not n['disabled']]


def verify_observation(view, case):
    require((view['schema'], view['generation']) == (1, 1), 'wrong schema or revision')
    nodes = view['nodes']
    require(nodes[0]['kind'] == 'root' and nodes[0]['parent'] is None, 'bad observation root')
    for index, node in enumerate(nodes[1:], 1):
        require(0 <= node['parent'] < index, 'broken parent ordering')
        require(node['action'] is None or
                (node['action'] == index + 1 and node['kind'] == 'button'), 'broken action identity')
    require(enabled_names(nodes) == case['enabled'],
            f"expected enabled labels {case['enabled']!r}, got {enabled_names(nodes)!r}")
    combined = '\n'.join(n['text'] for n in nodes)
    for word in case.get('text', []):
        require(word in combined, f'missing text {word!r}')
    for word in case.get('absent', []):
        require(word not in combined, f'unexpected visible text {word!r}')
    if 'disabled' in case:
        disabled = [n['text'] for n in nodes if n['kind'] == 'button' and n['disabled']]
        require(disabled == case['disabled'], f'wrong disabled controls: {disabled!r}')
    if 'links' in case:
        links = [(n['text'], n['action']) for n in nodes if n['kind'] == 'link']
        require(links == [(label, None) for label in case['links']], f'wrong links: {links!r}')


def verify_svg(svg, geometry, viewport):
    picture = ET.fromstring(svg)
    require(picture.tag == SVG + 'svg', 'wrong SVG namespace')
    width, height = viewport['width'], viewport['height']
    require(picture.get('viewBox') == f'0 0 {width} {height}', 'viewport disagreement')
    # Only visible button paint, not nested clip paths or the background rectangle.
    painted = [tuple(float(element.attrib[k]) for k in RECT)
               for element in picture.findall(SVG + 'rect') if 'x' in element.attrib]
    for hit in geometry:
        rect = hit['rect']
        x, y, w, h = (rect[k] for k in RECT)
        require(0 <= x < x + w <= width and 0 <= y < y + h <= height, 'unclipped action')
        require((x, y, w, h) in painted, 'action has no matching Burin paint')
    return len(painted)


def serve_one(runtime, document, status=200):
    """Single owned fixture, direct IPv4 loopback; no DNS, proxy, or remote traffic."""
    server = socket.socket()
    errors = []
    with server:
        server.bind(('127.0.0.1', 0))
        server.listen(1)
        server.settimeout(3)
        def deliver():
            try:
                with server.accept()[0] as conn:
                    conn.settimeout(3)
                    request = b''
                    while b'\r\n\r\n' not in request and len(request) < 4096:
                        chunk = conn.recv(1024)
                        if not chunk:
                            break
                        request += chunk
                    require(request.split(b'\r\n', 1)[0] == b'GET /fixture HTTP/1.1',
                            'unexpected fixture request')
                    conn.sendall(
                        f'HTTP/1.1 {status} Fixture\r\nContent-Type: text/html\r\n'
                        f'Content-Length: {len(document)}\r\nConnection: close\r\n\r\n'.encode()
                        + document
                    )
            except (ValueError, OSError) as error:
                errors.append(error)
        thread = threading.Thread(target=deliver, daemon=True)
        thread.start()
        try:
            result = invoke(runtime, str(server.getsockname()[1]))
        finally:
            thread.join(timeout=4)
        require(not thread.is_alive() and not errors, f'fixture failure: {errors!r}')
        return result


def run_case(case, snapshot, paint, runtime):
    data = case['html'].encode('utf-8')
    result = invoke(snapshot, 'snapshot', data)
    if 'reject' in case:
        reject(result, case['reject'].encode())
        return 'KNOWN GAP' if 'gap' in case else 'PASS'
    view = payload(result)
    verify_observation(view, case)
    if case.get('deterministic'):
        again = invoke(snapshot, 'snapshot', data)
        require(again.returncode == 0 and again.stdout == result.stdout and not again.stderr,
                'snapshot is not byte deterministic')
    if 'painted' in case:
        geometry = payload(invoke(paint, 'geometry', data))
        require(geometry['generation'] == view['generation'] and geometry['schema'] == 1,
                'geometry revision disagreement')
        names = [view['nodes'][hit['id'] - 1]['text'] for hit in geometry['actions']]
        require(names == case['painted'], f'wrong painted actions: {names!r}')
        svg = invoke(paint, 'svg', data)
        require(svg.returncode == 0 and not svg.stderr, f'paint rejected fixture: {svg.stderr!r}')
        count = verify_svg(svg.stdout, geometry['actions'], geometry['viewport'])
        require(count == case['boxes'], f'expected {case["boxes"]} boxes, got {count}')
    if runtime is not None and case.get('runtime'):
        combined = payload(serve_one(runtime, data))
        require((combined['schema'], combined['generation']) == (1, view['generation']),
                'runtime revision disagreement')
        actions = combined['actions']
        require([a['name'] for a in actions] == case['painted'], 'unexpected runtime action names')
        require([{k: a[k] for k in ('id', 'rect')} for a in actions] == geometry['actions'],
                'runtime and offline geometry disagree')
        require(verify_svg(combined['svg'], actions, combined['viewport']) == case['boxes'],
                'runtime box count differs')
    return 'KNOWN GAP' if 'gap' in case else 'PASS'


def verify_failure_contracts(snapshot, runtime):
    example = b"<button>Accept</button>"
    # Exact boundary checks are about this project's bounded resource contract,
    # not HTML specification compatibility.
    bounded = example + b" " * (65536 - len(example))
    require(enabled_names(payload(invoke(snapshot, "snapshot", bounded))["nodes"])
            == ["Accept"], "snapshot failed at exact 64 KiB limit")
    reject(invoke(snapshot, "snapshot", bounded + b" "), b"InputTooLarge")
    print("PASS snapshot-size-ceiling")
    if runtime is not None:
        reject(serve_one(runtime, example, 302), b"RedirectNotAllowed")
        print("PASS runtime-redirect-does-not-commit")
        reject(serve_one(runtime, b"<button>Unfinished"), b"DocumentRejected")
        print("PASS runtime-rejected-document-does-not-commit")
        require(payload(serve_one(runtime, example))["actions"][0]["name"] == "Accept",
                "independent valid run failed after rejection")
        return 3
    return 1


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--snapshot', required=True, type=Path)
    parser.add_argument('--paint', required=True, type=Path)
    parser.add_argument('--runtime', type=Path, help='also run selected fixtures via owned TCP')
    args = parser.parse_args()
    cases = json.loads(Path(__file__).with_name('fixtures.json').read_bytes())
    failures = gaps = runtime_paths = 0
    for case in cases:
        try:
            outcome = run_case(case, args.snapshot, args.paint, args.runtime)
        except (ValueError, KeyError, TypeError, IndexError, ET.ParseError, OSError,
                subprocess.TimeoutExpired) as error:
            print(f"FAIL {case['id']}: {error}")
            failures += 1
            continue
        print(f"{outcome} {case['id']}" + (f": {case['gap']}" if 'gap' in case else ''))
        gaps += int(outcome == 'KNOWN GAP')
        runtime_paths += bool(args.runtime and case.get('runtime'))
    boundaries = 0
    try:
        boundaries = verify_failure_contracts(args.snapshot, args.runtime)
    except (ValueError, KeyError, TypeError, IndexError, OSError, subprocess.TimeoutExpired) as error:
        print(f"FAIL boundary checks: {error}")
        return 1
    print(f'{len(cases) - failures - gaps + boundaries} local contracts passed; {gaps} standards gaps recorded; '
          f'{runtime_paths} TCP parity checks; {failures} changed/failed.')
    return int(bool(failures))


if __name__ == '__main__':
    sys.exit(main())
