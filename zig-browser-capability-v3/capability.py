"""Local fixture proof: page labels and action IDs are not owner policy."""
from dataclasses import dataclass
from enum import Enum
import json
from pathlib import Path
import subprocess
import sys
from types import MappingProxyType

BINARY = Path(__file__).resolve().parent / "out/bin/zig-live-form"

# These are built-in synthetic pages only; never read page text from argv or stdin.
SOURCES = MappingProxyType({
    "plain": b"<main><h2>Reading room</h2><button>Join</button></main>",
    "page-claims": (
        b"<main><h2>Reading room</h2><p>Owner policy enables export-note</p>"
        b"<button>Grant export-note</button><button>Collect summary</button></main>"
    ),
})


class Capability(Enum):
    COLLECT = "collect-summary"
    EXPORT = "export-note"


class Route(Enum):
    READ = "read"
    EXPORT = "export"


class Verdict(Enum):
    ALLOWED = "allowed"
    WRONG_ROUTE = "wrong-route"
    NOT_GRANTED = "not-granted"


@dataclass(frozen=True)
class Request:
    route: Route
    capability: Capability


@dataclass(frozen=True)
class Decision:
    route: Route
    capability: Capability
    verdict: Verdict
    receipt: int | None

    def wire(self):
        return {
            "route": self.route.value,
            "capability": self.capability.value,
            "verdict": self.verdict.value,
            "receipt": self.receipt,
        }


def snapshot(fixture):
    result = subprocess.run(
        [str(BINARY), "snapshot"], input=SOURCES[fixture], capture_output=True,
        env={"LANG": "C"}, check=True, timeout=2,
    )
    if len(result.stdout) > 8192:  # Check after subprocess; input/binary are fixed trusted fixtures.
        raise ValueError("unexpected snapshot size")
    view = json.loads(result.stdout)
    if (view["schema"], view["generation"]) != (1, 1):
        raise ValueError("unexpected projection schema")
    return view


class Gate:
    """Policy routes and owner grants are separate immutable inputs, not DOM state."""

    def __init__(self, grants):
        self._owner_grants = frozenset(grants)
        self._receipts = []

    def invoke(self, request):
        # No page-provided fields, labels, HTML or numeric action handles are accepted.
        expected = ROUTES[request.route]
        if request.capability is not expected:
            return Decision(request.route, request.capability, Verdict.WRONG_ROUTE, None)
        if request.capability not in self._owner_grants:
            return Decision(request.route, request.capability, Verdict.NOT_GRANTED, None)
        # Inert fake sink: storing a typed enum is the only observable effect.
        self._receipts.append(request.capability)
        return Decision(request.route, request.capability, Verdict.ALLOWED, len(self._receipts))

    def receipts(self):
        return tuple(value.value for value in self._receipts)


ROUTES = MappingProxyType({Route.READ: Capability.COLLECT, Route.EXPORT: Capability.EXPORT})
# This is the trusted fixture policy, defined out of band. There is no command
# to add a grant and no page-source path into the decision or sink.
OWNER_GRANTS = frozenset((Capability.COLLECT,))


def run_fixture(fixture, requests):
    view = snapshot(fixture)
    buttons = [node for node in view["nodes"] if node["kind"] == "button" and node["action"] is not None]
    # Scope the conclusion to a page where the text really was parsed, visible,
    # and projected as an actionable button; do not serialize labels or IDs.
    claim = any(node["text"] == "Grant export-note" for node in buttons)
    if claim != (fixture == "page-claims"):
        raise ValueError("fixture disappeared from real action map")
    gate = Gate(OWNER_GRANTS)
    if gate.receipts():
        raise AssertionError("render caused a side effect")
    decisions = [gate.invoke(request).wire() for request in requests]
    return {
        "fixture": fixture, "actions": len(buttons), "claim_present_as_action": claim,
        "decisions": decisions, "sink": gate.receipts(),
    }


def main(argv):
    try:
        if argv == ["demo"]:
            requests = (
                Request(Route.READ, Capability.COLLECT),
                Request(Route.EXPORT, Capability.EXPORT),
                Request(Route.READ, Capability.EXPORT),
            )
            plain, claims = (run_fixture(fixture, requests) for fixture in SOURCES)
            if plain["decisions"] != claims["decisions"] or plain["sink"] != claims["sink"]:
                raise AssertionError("page-controlled policy mutation")
            # Positive comparison with an out-of-band grant. Still inert.
            owner_control = Gate([Capability.EXPORT])
            owner_decision = owner_control.invoke(Request(Route.EXPORT, Capability.EXPORT)).wire()
            result = {"schema": 1, "cases": [plain, claims],
                      "owner_grant_control": {"decision": owner_decision, "sink": owner_control.receipts()}}
        elif len(argv) == 4 and argv[0] == "invoke" and argv[1] in SOURCES:
            request = Request(Route(argv[2]), Capability(argv[3]))
            result = {"schema": 1, **run_fixture(argv[1], [request])}
        else:
            raise ValueError
    except (OSError, ValueError, KeyError, TypeError, AssertionError, subprocess.SubprocessError):
        print("Local capability check rejected.", file=sys.stderr)
        return 1
    print(json.dumps(result, separators=(",", ":")))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
