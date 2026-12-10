#!/bin/sh
set -eu
if [ "$#" -ne 5 ]; then
  echo "usage: $0 PINNED_CHROMIUM WPT_RESOURCE_DIR EXACT_V81_LEDGER V81_HTML_CLI V82_HTML_CLI" >&2
  exit 1
fi
cd "$(dirname "$0")"
python3 -B verify82.py --chromium "$1" --wpt "$2" --ledger "$3" --baseline "$4" --candidate "$5" --blobs wpt-blobs.json --out native-proof.json --retention
python3 -B seal82.py --prior "$3" --proof native-proof.json --out release-html-v82.json
