"""Structural syntax check for Objective-C / Objective-C++ sources.

The build host for this project is macOS (see .github/workflows/build.yml), so
sources written on Windows cannot be compiled locally. This script uses
tree-sitter's Objective-C grammar to parse each file and report ERROR / MISSING
nodes, which catches unbalanced braces, unterminated strings and similar
mechanical breakage before it reaches CI.

Usage:
    python .tools/objc_check.py <file-or-dir> [...]
Exit code is non-zero when any file fails to parse cleanly.
"""

import os
import re
import sys

# tree-sitter is a dev-only dependency: CI does not install it, so this script is
# not part of `make test`. Set DSH_PYLIB to a directory holding the tree_sitter
# wheels when they are not importable from the default path.
_PYLIB = os.environ.get("DSH_PYLIB")
if _PYLIB:
    sys.path.insert(0, _PYLIB)

try:
    import tree_sitter  # noqa: E402
    import tree_sitter_objc  # noqa: E402
except ImportError:
    print("tree_sitter / tree_sitter_objc not importable.\n"
          "Install them, or point DSH_PYLIB at a directory that provides them.",
          file=sys.stderr)
    sys.exit(2)

EXTS = {".m", ".mm", ".h"}

# Objective-C++ cannot be parsed with the Objective-C grammar (it rejects C++
# constructs outright), so those files are reported as skipped rather than
# failed. `antforest/antforest.mm` is the only such file in this project.
UNSUPPORTED = {".mm"}

_parser = tree_sitter.Parser(tree_sitter.Language(tree_sitter_objc.language()))

# tree-sitter parses the raw token stream without running the C preprocessor.
# Two Foundation idioms therefore look like invalid C and need normalising:
#
#   typedef NS_ENUM(T, N) { ... };   really is   typedef enum N { ... } N;
#       (the grammar requires the trailing declarator name)
#   NS_ASSUME_NONNULL_BEGIN/END      are bare tokens with no `#`, so they parse
#       as stray identifiers.
#
# Every rule is newline-preserving so reported line numbers stay accurate.
_BLOCK_RULES = [
    (re.compile(
        r"typedef\s+NS_(?:CLOSED_|ERROR_)?(?:ENUM|OPTIONS)\s*\(\s*[A-Za-z_][\w\s]*?,\s*([A-Za-z_]\w*)\s*\)"
        r"\s*(\{[^{}]*\})\s*;"),
     r"typedef enum \1 \2 \1;"),
]

_TOKEN_RULES = [
    (re.compile(r"\bNS_(?:CLOSED_|ERROR_)?(?:ENUM|OPTIONS)\s*\(\s*[A-Za-z_][\w\s]*?,\s*([A-Za-z_]\w*)\s*\)"),
     r"enum \1 \1"),
    (re.compile(r"\bNS_ASSUME_NONNULL_(?:BEGIN|END)\b"), ""),
]


def normalize(text):
    """Apply the macro rules without changing line numbering."""
    for pattern, repl in _BLOCK_RULES:
        text = pattern.sub(repl, text)
    for pattern, repl in _TOKEN_RULES:
        text = pattern.sub(repl, text)
    return text


def walk_errors(node, out, depth=0):
    """Collect ERROR / MISSING nodes, skipping subtrees already reported."""
    if node.type == "ERROR" or node.is_missing:
        out.append((node.type, node.start_point, node.end_point,
                    "MISSING" if node.is_missing else "ERROR"))
        return
    for child in node.children:
        walk_errors(child, out, depth + 1)


def check_file(path):
    with open(path, "rb") as fh:
        src = fh.read()
    src = normalize(src.decode("utf-8", errors="replace")).encode("utf-8")
    tree = _parser.parse(src)
    root = tree.root_node
    problems = []
    walk_errors(root, problems)
    return problems, root.end_point[0] + 1


def collect(paths):
    files = []
    for p in paths:
        if os.path.isdir(p):
            for base, _dirs, names in os.walk(p):
                for n in names:
                    if os.path.splitext(n)[1] in EXTS:
                        files.append(os.path.join(base, n))
        elif os.path.isfile(p):
            files.append(p)
    return sorted(files)


def main(argv):
    if not argv:
        print("usage: objc_check.py <file-or-dir> [...]", file=sys.stderr)
        return 2
    files = collect(argv)
    if not files:
        print("no Objective-C sources found", file=sys.stderr)
        return 2

    failed = 0
    skipped = 0
    for path in files:
        rel = os.path.relpath(path)
        if os.path.splitext(path)[1] in UNSUPPORTED:
            skipped += 1
            print(f"skip {rel}  (Objective-C++ not supported by this grammar)")
            continue
        problems, nlines = check_file(path)
        if problems:
            failed += 1
            print(f"FAIL {rel}  ({nlines} lines, {len(problems)} problem(s))")
            for ptype, start, end, kind in problems[:20]:
                print(f"       {kind} '{ptype}' at line {start[0] + 1}, col {start[1] + 1}"
                      f" .. line {end[0] + 1}, col {end[1] + 1}")
            if len(problems) > 20:
                print(f"       ... {len(problems) - 20} more")
        else:
            print(f"ok   {rel}  ({nlines} lines)")

    print()
    checked = len(files) - skipped
    print(f"{checked - failed}/{checked} files parsed cleanly"
          + (f", {skipped} skipped" if skipped else ""))
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
