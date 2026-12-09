"""Deterministic binary64 rounding holdout in real Chromium and the Zig CLI."""
import argparse
import hashlib
import json
import math
from pathlib import Path
import random
import struct

from chromium_test262 import chromium_identity, reference_tests, run_zig

SEED = 0xB1A50D
LENGTHS = (1,2,50,51,52,53,54,55,56,63,64,65,1022,1023,1024,1025)

def generated():
    rng = random.Random(SEED)
    for label, prefix, radix_format in (("binary","0b","b"),("octal","0o","o"),("hex","0x","x")):
        for length in LENGTHS:
            # Include exact powers, all-ones carries, true halfway values, and
            # sticky-bit tails across normal/overflow and safe-integer boundaries.
            shifted = 1 << (length - 1)
            near_tie = shifted | (1 << (length - 54)) if length >= 54 else shifted
            for trial, value in enumerate((shifted, 2*shifted-1, near_tie,
                                           rng.getrandbits(length-1) | shifted)):
                digits = format(value, radix_format)
                group = 2 + length % 5
                syntax = digits[:len(digits)%group]
                syntax = "_".join(filter(None, (syntax, *(digits[i:i+group]
                    for i in range(len(digits)%group,len(digits),group)))))
                sign = "-" if (length+trial)%2 else ""
                native_value = -value if sign else value
                yield f"{label}:{length}:{trial}", sign + prefix + syntax, native_value

def observed(value):
    if value.get("kind") != "number":
        raise ValueError("not a Number")
    if value.get("special") in ("Infinity", "-Infinity"):
        return "fff0000000000000" if value["special"].startswith("-") else "7ff0000000000000"
    return struct.pack(">d",float(value["value"])).hex()

def reference_bits(value):
    try:
        converted = float(value)
    except OverflowError:
        converted = -math.inf if value < 0 else math.inf
    return observed({"kind":"number", "special":"-Infinity" if converted < 0 else "Infinity"}) \
        if math.isinf(converted) else struct.pack(">d",converted).hex()

def main():
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--chromium",type=Path,required=True)
    parser.add_argument("--zig",type=Path,required=True)
    parser.add_argument("--output",type=Path,required=True)
    args=parser.parse_args()
    exe,version,digest=chromium_identity(args.chromium,"158.0.8127.107")
    fixtures=list(generated())
    browser=reference_tests(exe,[dict(id=id, source=source, target=True) for id,source,_ in fixtures])
    rows=[]
    zig=str(args.zig.resolve())
    for ((id, source, exact), chrome) in zip(fixtures,browser,strict=True):
        expected=reference_bits(exact)
        native=run_zig(zig,source)
        try:
            pair=(observed(chrome["value"]), observed(native))
        except (KeyError, TypeError, ValueError, OverflowError):
            pair=None
        rows.append(dict(id=id,source_sha256=hashlib.sha256(source.encode()).hexdigest(),
                         expected=expected,observed=pair,match=pair==(expected,expected)))
    passes=sum(r["match"] for r in rows)
    args.output.write_text(json.dumps(dict(chromium_version=version,chromium_sha256=digest,
        seed=SEED,total=len(rows),passed=passes,rows=rows),indent=2)+"\n")
    return int(passes != len(rows))

if __name__ == "__main__":
    raise SystemExit(main())
