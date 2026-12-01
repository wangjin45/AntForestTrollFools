"""Check that every framework the sources import is actually linked.

The Makefile links a fixed list: Foundation, UIKit, QuartzCore, CoreGraphics, WebKit.
If any source imports a header from a framework outside that list, the link step fails
with undefined symbols -- a failure that only appears on macOS, and that no other check
here can see.

Public frameworks ship their headers as `<Framework/Header.h>`; system headers
(`<stdlib.h>`, `<math.h>`) are not frameworks and are ignored.
"""
import io
import os
import re
import sys

REPO_ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
MAKEFILE = os.path.join(REPO_ROOT, "Makefile")

FRAMEWORK_IMPORT = re.compile(r'#import\s+<([A-Za-z_]\w*)/')
LINKED = re.compile(r'-framework\s+(\w+)')

# Header roots that are libraries/runtime, never linked with `-framework`.
# `<objc/objc.h>` comes from the Objective-C runtime, which the compiler links
# implicitly; the rest are part of libSystem or always-available libraries.
NON_FRAMEWORK_ROOTS = {
    "objc", "dispatch", "os", "mach", "mach-o", "sys", "uuid", "pthread",
    "libkern", "CommonCrypto", "zlib", "sqlite3", "xlocale", "crt_externs",
    "Availability", "TargetConditionals", "osdep",
}


def source_files():
    """Expand SOURCES the same way tools/verify_makefile_sources.py does."""
    makefile = io.open(MAKEFILE, encoding="utf-8").read()
    match = re.search(r'^SOURCES\s*:?=\s*(.*?)(?=^\w+\s*:?=|\Z)', makefile, re.M | re.S)
    if not match:
        return []
    body = match.group(1).replace("\\\n", " ")

    paths = []
    for wildcard, literal in re.findall(r'\$\(wildcard\s+([^)]+)\)|(\S+)', body):
        if wildcard:
            directory = os.path.join(REPO_ROOT, os.path.dirname(wildcard))
            suffix = os.path.splitext(wildcard)[1]
            if os.path.isdir(directory):
                for name in sorted(os.listdir(directory)):
                    if name.endswith(suffix):
                        paths.append(os.path.join(directory, name))
        elif literal:
            paths.append(os.path.join(REPO_ROOT, literal))
    return paths


def main():
    try:
        sys.stdout.reconfigure(encoding="utf-8", errors="replace")
    except Exception:  # noqa: BLE001
        pass

    makefile = io.open(MAKEFILE, encoding="utf-8").read()
    linked = set(LINKED.findall(makefile))
    if not linked:
        print("FAIL: no -framework flags found in the Makefile")
        return 1

    imported = {}
    for path in source_files():
        if not os.path.isfile(path):
            continue
        text = io.open(path, encoding="utf-8").read()
        for framework in FRAMEWORK_IMPORT.findall(text):
            if framework in NON_FRAMEWORK_ROOTS:
                continue
            imported.setdefault(framework, set()).add(os.path.relpath(path, REPO_ROOT))

    missing = {fw: files for fw, files in imported.items() if fw not in linked}
    if missing:
        print(f"FAIL: {len(missing)} imported framework(s) are not linked\n")
        for framework in sorted(missing):
            sample = sorted(missing[framework])[:3]
            print(f"  {framework}: imported by {len(missing[framework])} file(s), "
                  f"e.g. {sample}")
        print(f"\n  linked frameworks: {sorted(linked)}")
        return 1

    print(f"ok: {len(imported)} imported framework(s) all linked "
          f"({', '.join(sorted(linked))})")
    return 0


if __name__ == "__main__":
    sys.exit(main())
