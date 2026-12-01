"""Report unique MTop operation coverage of the port.

Sesame-GR exposes its RPC surface through `ApplicationHook.requestString(...)`
calls. `tools/sesame-operations.txt` is the vendored list of the 576 distinct
operation names found across the Android sources, so coverage can be measured
reproducibly without the Java checkout.

An operation counts as covered when either:
  * the generated catalog in antforest/Port/Rpc contains a builder for it, or
  * a hand-written module under antforest/Port calls it directly.

Run this after adding a module or regenerating the catalog:

    python3 tools/coverage_report.py
"""
import io
import os
import re
import sys

REPO_ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
RPC = os.path.join(REPO_ROOT, "antforest", "Port", "Rpc")
MODULE_DIR = os.path.join(REPO_ROOT, "antforest", "Port")
UNIVERSE = os.path.join(REPO_ROOT, "tools", "sesame-operations.txt")

# Operations called from hand-written modules rather than the generated catalog.
# Modules reach AFRpc through `callOperation:`, `callOperationSync:` or the older
# local `call:` helper, so match the whole family instead of one spelling.
MODULE_OP_RE = re.compile(r'call\w*:@"([A-Za-z0-9_.]+)"')
GEN_OP_RE = re.compile(r'//+ MTop: `([^`]+)`')

MIN_COVERAGE = float(os.environ.get("MIN_COVERAGE", "0.68"))


def main():
    if not os.path.isfile(UNIVERSE):
        print(f"missing operation list: {UNIVERSE}", file=sys.stderr)
        return 2

    universe = {l.strip() for l in io.open(UNIVERSE, encoding="utf-8") if l.strip()}

    generated = set()
    for name in os.listdir(RPC):
        if not name.endswith(".m"):
            continue
        text = io.open(os.path.join(RPC, name), encoding="utf-8").read()
        generated.update(GEN_OP_RE.findall(text))

    handwritten = set()
    for name in os.listdir(MODULE_DIR):
        if not name.endswith(".m"):
            continue
        text = io.open(os.path.join(MODULE_DIR, name), encoding="utf-8").read()
        handwritten.update(MODULE_OP_RE.findall(text))

    covered = (generated | handwritten) & universe
    missing = universe - covered
    exclusive = (handwritten - generated) & universe
    pct = 100.0 * len(covered) / len(universe)

    print(f"Sesame-GR unique operations : {len(universe)}")
    print(f"Generated catalog operations: {len(generated & universe)}")
    print(f"Called from module code     : {len(handwritten & universe)}")
    print(f"  of which hand-ported only : {len(exclusive)}")
    print(f"Covered (union)             : {len(covered)}")
    print(f"Not yet covered             : {len(missing)}")
    print(f"Coverage                    : {pct:.1f}%")

    ns = {}
    for op in missing:
        ns[".".join(op.split(".")[:3])] = ns.get(".".join(op.split(".")[:3]), 0) + 1
    if ns:
        print("\nTop remaining namespaces:")
        for key, count in sorted(ns.items(), key=lambda kv: -kv[1])[:12]:
            print(f"  {count:4}  {key}")

    if len(covered) / len(universe) < MIN_COVERAGE:
        print(f"\nFAIL coverage {pct:.1f}% is below the floor of {MIN_COVERAGE * 100:.0f}%",
              file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
