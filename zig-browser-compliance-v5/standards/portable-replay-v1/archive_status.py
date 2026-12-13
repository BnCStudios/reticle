#!/usr/bin/env python3
"""Report exact original HTML and direct stylesheet availability without launching engines."""
from argparse import ArgumentParser
from collections import Counter
from hashlib import sha256
from pathlib import Path
import json
import re

MANIFEST_SHA = 'dd4e58348c5bc970541feb20ac72a0696ac6d4d5f76c9911bc11f5283c9b0db4'
HEX = re.compile(r'[0-9a-f]{64}\Z')
MAX_FILE = 10_000_000


def read_checked(path, size_limit):
    if path.is_symlink() or not path.is_file() or path.stat().st_size > size_limit:
        raise ValueError(f'Not a bounded regular input: {path.name}')
    with path.open('rb') as f:
        body = f.read(size_limit + 1)
    if len(body) > size_limit:
        raise ValueError(f'Input exceeds limit: {path.name}')
    return body


def verify_object(objects, pin):
    if pin is None:
        return 'historical_pin_missing'
    key, size = pin['sha256'], pin['size']
    if not HEX.fullmatch(key) or type(size) is not int or not (0 < size <= MAX_FILE):
        raise ValueError('Invalid object pin')
    path = objects / key
    if path.is_symlink():
        raise ValueError(f'Linked object: {key}')
    if not path.exists():
        return 'pinned_body_missing'
    body = read_checked(path, size)
    if len(body) != size or sha256(body).hexdigest() != key:
        raise ValueError(f'Object differs from pin: {key}')
    return 'verified'


def audit(root):
    data = read_checked(root / 'seed.json', 100_000)
    if sha256(data).hexdigest() != MANIFEST_SHA:
        raise ValueError('Frozen manifest digest differs')
    m = json.loads(data)
    objects = root / 'objects'
    if objects.is_symlink() or not objects.is_dir():
        raise ValueError('Invalid objects directory')

    census = {}
    def check(url, pin):
        if url not in census:
            census[url] = (pin, verify_object(objects, pin))
        previous_pin, result = census[url]
        if previous_pin != pin:
            raise ValueError(f'Conflicting historical pin: {url}')
        return result

    cases = {}
    complete_docs = complete_css = 0
    for row in m['sites']:
        document = verify_object(objects, row['document'])
        styles = [
            {'url': item['url'], 'pin': item['pin'], 'status': check(item['url'], item['pin'])}
            for item in row['styles']
        ]
        incomplete = [item for item in styles if item['status'] != 'verified']
        complete_docs += document == 'verified'
        complete_css += not incomplete
        if document != 'verified':
            stage = 'document_missing'
        elif incomplete:
            stage = 'direct_stylesheet_inputs_incomplete'
        elif row['profile'] not in ('meaningful', 'blank'):
            stage = 'replay_profile_not_qualified'
        else:
            stage = 'ready_for_existing_css_only_control'
        cases[row['id']] = {
            'url': row['url'], 'document': document, 'direct_stylesheets': styles,
            'next_stage': stage,
        }

    state = Counter(status for _, status in census.values())
    return {
        'manifest_sha256': MANIFEST_SHA,
        'scope': 'Frozen original HTML and unique direct stylesheet URLs only. No engine launch or site credit.',
        'documents': {'verified': complete_docs, 'total': len(cases)},
        'sites_with_all_direct_stylesheets': complete_css,
        'unique_direct_stylesheets': {
            'total': len(census), 'verified': state['verified'],
            'pinned_body_missing': state['pinned_body_missing'],
            'historical_pin_missing': state['historical_pin_missing'],
        },
        'cases': cases,
    }


def main():
    parser = ArgumentParser(description=__doc__)
    parser.add_argument('seed', type=Path)
    parser.add_argument('--out', type=Path, required=True)
    a = parser.parse_args()
    report = audit(a.seed)
    with a.out.open('x', encoding='utf-8') as f:
        json.dump(report, f, sort_keys=True, indent=2)
        f.write('\n')


if __name__ == '__main__':
    main()
