"""Check that every port-layer type/function a .m uses is actually imported.

This is the single most likely compile error in a hand-written module: using
`AFField`, `AFRpcResponse`, `AFTaskModule` or an `AFGen*` helper without importing the
header that declares it. The error shows up as "unknown type name" or "implicit
declaration of function", and nothing else in this toolchain notices -- the tree
still parses and every selector still resolves.

Transitive includes count: if AFTaskModule.h imports AFConfig.h, a module that only
imports AFTaskModule.h is fine.
"""
import collections
import io
import os
import re
import sys

REPO_ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
PORT_DIR = os.path.join(REPO_ROOT, "antforest", "Port")
RPC_DIR = os.path.join(PORT_DIR, "Rpc")

IMPORT_RE = re.compile(r'#import\s+"([^"]+)"')

# symbol / symbol-prefix -> header that declares it
SYMBOL_HEADERS = {
    "AFField": "AFConfig.h",
    "AFConfig": "AFConfig.h",
    "AFDailyLedger": "AFConfig.h",
    "AFRpc": "AFRpc.h",
    "AFRpcResponse": "AFRpc.h",
    "AFTaskModule": "AFTaskModule.h",
    "AFRunOutcome": "AFTaskModule.h",
    "AFRunCompletion": "AFTaskModule.h",
    "AFTaskRegistry": "AFTaskModule.h",
    "AFGen": "AFGenSupport.h",
}


def collect_files():
    files = {}
    for directory in (PORT_DIR, RPC_DIR):
        if not os.path.isdir(directory):
            continue
        for name in os.listdir(directory):
            if name.endswith(".h") or name.endswith(".m"):
                files[name] = os.path.join(directory, name)
    return files


def build_include_graph(files):
    """{filename: set of directly imported filenames (basename only)}"""
    graph = {}
    for name, path in files.items():
        text = io.open(path, encoding="utf-8").read()
        graph[name] = {os.path.basename(target) for target in IMPORT_RE.findall(text)}
    return graph


def reachable(start, graph):
    seen = set()
    stack = list(graph.get(start, ()))
    while stack:
        current = stack.pop()
        if current in seen:
            continue
        seen.add(current)
        stack.extend(graph.get(current, ()))
    return seen


def main():
    try:
        sys.stdout.reconfigure(encoding="utf-8", errors="replace")
    except Exception:  # noqa: BLE001
        pass

    files = collect_files()
    graph = build_include_graph(files)

    problems = []
    checked = 0

    for name, path in sorted(files.items()):
        if not name.endswith(".m"):
            continue
        text = io.open(path, encoding="utf-8").read()
        visible = reachable(name, graph) | {name}

        needed = collections.OrderedDict()
        for symbol, header in SYMBOL_HEADERS.items():
            pattern = r'\b' + re.escape(symbol)
            if re.search(pattern, text):
                needed[header] = symbol
        for match in re.finditer(r'\bAF(\w+)RpcCall\b', text):
            needed[f"AF{match.group(1)}RpcCall.h"] = f"AF{match.group(1)}RpcCall"

        for header, symbol in needed.items():
            checked += 1
            if header in visible:
                continue
            problems.append(f"{name} uses {symbol} but does not reach {header}")

    if problems:
        print(f"FAIL: {len(problems)} missing include(s)\n")
        for problem in problems:
            print("  " + problem)
        return 1

    print(f"ok: {checked} symbol/header pairs reachable from their users")
    return 0


if __name__ == "__main__":
    sys.exit(main())
