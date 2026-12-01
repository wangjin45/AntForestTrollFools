"""Check that a declared method and its definition agree on parameter types.

The selector resolver compares selector *names* only. A header declaring

    - (BOOL)handleThing:(NSString *)thing;

and an implementation writing

    - (BOOL)handleThing:(NSInteger)thing { ... }

is a clang error ("conflicting parameter types"), and nothing in this repo sees it:
the selector matches, the file parses, every reference resolves.

This compares the normalised parameter type list between the declaration in the class's
own header and the definition in the @implementation.
"""
import io
import os
import re
import sys

REPO_ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
PORT_DIR = os.path.join(REPO_ROOT, "antforest", "Port")
RPC_DIR = os.path.join(PORT_DIR, "Rpc")

METHOD_START = re.compile(r'^\s*([-+])\s*\(')
PARAM_TYPE = re.compile(r':\s*\(([^)]*)\)')


def normalise(text):
    return re.sub(r'\s+', ' ', text.replace('*', ' * ')).strip()


def collect(path):
    """Return {(kind, selector): [param type, ...]} for methods with a body or ';'."""
    text = io.open(path, encoding="utf-8").read()
    result = {}
    lines = text.splitlines()
    pending = ""
    for line in lines:
        stripped = line.strip()
        if not stripped or stripped.startswith("//"):
            continue
        if not pending and not METHOD_START.match(line):
            continue
        pending += " " + stripped
        # Flush as soon as the signature is complete: either the body opens (`{`) --
        # including on a single-line definition that also closes -- or the line is a
        # declaration ending in ';'.
        if '{' in pending or stripped.endswith(";"):
            pass
        else:
            continue

        block = pending.split("{")[0].split(";")[0]
        pending = ""
        match = METHOD_START.match(block)
        if not match:
            continue
        labels = re.findall(r'([A-Za-z_]\w*)\s*:', block)
        if labels:
            selector = ":".join(labels) + ":"
        else:
            bare = re.search(r'\)\s*([A-Za-z_]\w*)', block)
            if not bare:
                continue
            selector = bare.group(1)
        types = tuple(normalise(t) for t in PARAM_TYPE.findall(block))
        result[(match.group(1), selector)] = types
    return result


def main():
    try:
        sys.stdout.reconfigure(encoding="utf-8", errors="replace")
    except Exception:  # noqa: BLE001
        pass

    declared = {}
    for name in sorted(os.listdir(PORT_DIR)):
        if name.endswith(".h"):
            for key, types in collect(os.path.join(PORT_DIR, name)).items():
                declared.setdefault(name[:-2], {})[key] = types
    for name in sorted(os.listdir(RPC_DIR)):
        if name.endswith(".h"):
            for key, types in collect(os.path.join(RPC_DIR, name)).items():
                declared.setdefault(name[:-2], {})[key] = types

    problems = []
    checked = 0
    for directory in (PORT_DIR, RPC_DIR):
        for name in sorted(os.listdir(directory)):
            if not name.endswith(".m"):
                continue
            path = os.path.join(directory, name)
            text = io.open(path, encoding="utf-8").read()
            blocks = re.findall(r'@implementation\s+(\w+)(.*?)@end', text, re.S)
            for cls, body in blocks:
                expected = declared.get(cls, {})
                for key, types in collect(os.path.join(directory, name)).items():
                    if key not in expected:
                        continue          # declared nowhere in that header
                    checked += 1
                    if expected[key] != types:
                        problems.append(
                            f"{name}: {cls} {key[1]} declared as {expected[key]} "
                            f"but defined as {types}")

    if problems:
        print(f"FAIL: {len(problems)} declaration/definition mismatch(es)\n")
        for problem in problems:
            print("  " + problem)
        return 1

    print(f"ok: {checked} declarations agree with their definitions on parameter types")
    return 0


if __name__ == "__main__":
    sys.exit(main())
