"""Rebuild tools/sesame-operations.txt, the coverage denominator.

The first version was built from `requestString("op", ...)` call sites only. That
silently excluded every class that builds its payload as a JSONObject and calls a
private wrapper instead -- GameCenterRpcCall is entirely that shape, so its 21
operations never entered the universe and adding a GameCenter builder could not
move the coverage number. The denominator was simply wrong.

Union of:
    ApplicationHook.requestString("op", ...)
    request("op", JSONObject)            (private wrapper style)

Tokens without a dot (`GET`, `POST` from an HTTP helper) are dropped.

Needs the Sesame-GR checkout, so this is not part of `make test`:

    SESAME_SRC=/path/to/Sesame-GR/app/src/main/java python3 tools/build_operation_universe.py
"""
import io
import os
import re
import sys

REPO_ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
DEFAULT_SRC = os.path.join(REPO_ROOT, os.pardir, "sg2", "app", "src", "main", "java")
SRC_ROOT = os.environ.get("SESAME_SRC", DEFAULT_SRC)
OUTPUT = os.path.join(REPO_ROOT, "tools", "sesame-operations.txt")

PATTERNS = (
    re.compile(r'requestString\s*\('),
    re.compile(r'\brequest\s*\('),
)

LITERAL = re.compile(r'"(?:[^"\\]|\\.)*"')


def matching_paren(text, open_index):
    depth = 0
    for index in range(open_index, len(text)):
        if text[index] == '(':
            depth += 1
        elif text[index] == ')':
            depth -= 1
            if depth == 0:
                return index
    return -1


def split_top_level(expression):
    parts, current, depth = [], [], 0
    for char in expression:
        if char in '([{':
            depth += 1
        elif char in ')]}':
            depth -= 1
        if char == ',' and depth == 0:
            parts.append(''.join(current))
            current = []
            continue
        current.append(char)
    parts.append(''.join(current))
    return [part.strip() for part in parts if part.strip()]


def operation_of_first_argument(call_open):
    """Unused placeholder retained so older imports keep working."""
    return call_open


def extract_operations(text, pattern):
    found = set()
    for match in pattern.finditer(text):
        open_index = match.end() - 1
        close_index = matching_paren(text, open_index)
        if close_index < 0:
            continue
        args = split_top_level(text[open_index + 1:close_index])
        if not args:
            continue
        pieces = split_top_level(args[0], '+') if False else [
            piece.strip() for piece in re.split(r'\+', args[0])]
        if not pieces or not all(LITERAL.fullmatch(piece) for piece in pieces):
            continue
        found.add(''.join(piece[1:-1] for piece in pieces))
    return found


def main():
    try:
        sys.stdout.reconfigure(encoding="utf-8", errors="replace")
    except Exception:  # noqa: BLE001
        pass

    if not os.path.isdir(SRC_ROOT):
        print(f"FAIL: upstream source not found at {SRC_ROOT}")
        return 1

    operations = set()
    for root, _dirs, files in os.walk(SRC_ROOT):
        for name in files:
            if not name.endswith(".java"):
                continue
            text = io.open(os.path.join(root, name), encoding="utf-8").read()
            for pattern in PATTERNS:
                operations.update(extract_operations(text, pattern))

    # MTop operation names are dotted; bare verbs come from an unrelated helper.
    operations = {op for op in operations if "." in op}
    if len(operations) < 500:
        print(f"FAIL: only {len(operations)} operations found -- source tree wrong?")
        return 1

    ordered = sorted(operations)
    io.open(OUTPUT, "w", encoding="utf-8", newline="\n").write("\n".join(ordered) + "\n")
    print(f"wrote {len(ordered)} operations to {os.path.relpath(OUTPUT, REPO_ROOT)}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
