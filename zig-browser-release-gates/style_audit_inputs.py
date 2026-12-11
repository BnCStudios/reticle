"""Fixed source profile for the offline Zig style package audit."""
import argparse
import json
from pathlib import Path

from checked_build_tree import GateError, check

DIRECTORIES = ("zig-browser-style/src", "zig-browser-style/tools")
FILES = (
    "zig-browser-style/build.zig",
    "zig-browser-style/tools/audit-map.mjs",
    "zig-browser-layout/grid_tracks.zig",
)


def project_style_sources(manifest, tree_oid, source, output):
    """Only a fresh projection may be used to execute this package audit."""
    return check(manifest, tree_oid, source, DIRECTORIES, FILES, output=output)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--tree", required=True, type=Path, help="Full recursive Git tree object")
    parser.add_argument("--tree-sha", required=True, help="Expected tree from the authenticated commit")
    parser.add_argument("--source", required=True, type=Path)
    parser.add_argument("--project", required=True, type=Path)
    args = parser.parse_args()
    try:
        tree = json.loads(args.tree.read_bytes())
        if not isinstance(tree, dict):
            raise GateError("invalid Git tree object")
        count = project_style_sources(tree, args.tree_sha, args.source, args.project)
    except (ValueError, OSError) as error:
        parser.exit(1, f"style audit source gate: {error}\n")
    print(f"Projected {count} checked style audit inputs from tree {args.tree_sha}.")


if __name__ == "__main__":
    main()
