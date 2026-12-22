#!/usr/bin/env python3
"""Parse verified apksigner certificate output; fail on empty or ambiguous signers."""
import re
import sys

SIGNER = re.compile(
    r"^(?:Signer #[1-9]\d* certificate|V\d+(?:[.-]\d+)? Signer(?: #[1-9]\d*)?: certificate)"
    r" SHA-256 digest:\s*([0-9A-Fa-f]{64})\s*$"
)

def fingerprint(text):
    values = {m.group(1).lower() for line in text.splitlines()
              if (m := SIGNER.fullmatch(line.strip()))}
    if len(values) != 1:
        raise ValueError("Expected exactly one verified signing certificate, observed " + str(len(values)))
    return values.pop()

if __name__ == "__main__":
    try:
        print(fingerprint(sys.stdin.read()))
    except ValueError as exc:
        raise SystemExit(str(exc))
