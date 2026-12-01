"""Assert the Makefile actually compiles every source the port layer needs.

This exists because of a real bug: the SOURCES list named only the first task
module, so the other nine were never compiled while AFPortBootstrap still called
them. Nothing local noticed, and the failure would only appear as undefined
symbols in the macOS link step -- i.e. exactly the kind of error this project has
no local compiler to catch.

The check resolves the Makefile's SOURCES (including wildcards) and asserts every
.m under antforest/Port/ and antforest/Port/Rpc/ is covered.
"""
import glob
import io
import os
import re
import sys

REPO_ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
MAKEFILE = os.path.join(REPO_ROOT, "Makefile")


def resolve_sources(text):
    """Expand the SOURCES assignment, following backslash continuations."""
    match = re.search(r'^SOURCES\s*:?=\s*(.*?)(?=^\w+\s*:?=|\Z)', text, re.M | re.S)
    if not match:
        return None
    body = match.group(1)
    body = body.replace("\\\n", " ")

    sources = []
    # Tokenise, expanding $(wildcard pattern) in place.
    for token in re.findall(r'\$\(wildcard\s+([^)]+)\)|(\S+)', body):
        pattern, literal = token
        if pattern:
            sources.extend(glob.glob(os.path.join(REPO_ROOT, pattern)))
        elif literal:
            sources.append(os.path.join(REPO_ROOT, literal))
    return {os.path.normpath(p) for p in sources}


def main():
    try:
        sys.stdout.reconfigure(encoding="utf-8", errors="replace")
    except Exception:  # noqa: BLE001
        pass

    if not os.path.isfile(MAKEFILE):
        print("FAIL: no Makefile")
        return 1

    text = io.open(MAKEFILE, encoding="utf-8").read()
    sources = resolve_sources(text)
    if not sources:
        print("FAIL: could not parse SOURCES from the Makefile")
        return 1

    required = set()
    for directory in ("antforest/Port", "antforest/Port/Rpc"):
        for path in glob.glob(os.path.join(REPO_ROOT, directory, "*.m")):
            required.add(os.path.normpath(path))
    # Core sources outside the Port tree are also mandatory.
    for literal in ("PortEntry.m", "antforest/AntForestManager.m", "antforest/StepSimulator.m"):
        required.add(os.path.normpath(os.path.join(REPO_ROOT, literal)))

    missing = sorted(required - sources)
    if missing:
        print(f"FAIL: {len(missing)} source(s) are not compiled by the Makefile:")
        for path in missing:
            print("  ", os.path.relpath(path, REPO_ROOT))
        return 1

    print(f"ok: all {len(required)} required sources are in SOURCES "
          f"({len(sources)} total entries)")
    return 0


if __name__ == "__main__":
    sys.exit(main())
