"""Cross-check every number quoted in the docs against the actual sources.

Several docs state counts (modules, generated methods, operations, coverage, test
scripts). They are written by hand and have drifted more than once -- a "13 checks"
that was really 17, a "595 operations" universe that was really 596. This computes the
real values and asserts the docs quote them.
"""
import io
import os
import re
import subprocess
import sys

REPO_ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
PORT_DIR = os.path.join(REPO_ROOT, "antforest", "Port")
RPC_DIR = os.path.join(PORT_DIR, "Rpc")
DOCS = os.path.join(REPO_ROOT, "docs")


def read(path):
    return io.open(path, encoding="utf-8").read()


def coverage_numbers():
    """Parse tools/coverage_report.py's output instead of recomputing it.

    An independent reimplementation drifted from it by 0.2% on the first try, which
    is the same failure mode as the earlier duplicated translation passes: one fact,
    two implementations, silent disagreement.
    """
    result = subprocess.run(
        [sys.executable, os.path.join(REPO_ROOT, "tools", "coverage_report.py")],
        capture_output=True, text=True, encoding="utf-8", errors="replace")
    values = {}
    for line in result.stdout.splitlines():
        match = re.match(r'([A-Za-z][^:]*?)\s*:\s*(.+?)\s*$', line)
        if match:
            values[match.group(1).strip()] = match.group(2)
    return values


def reality():
    entry = read(os.path.join(REPO_ROOT, "PortEntry.m"))
    modules = len(re.findall(r'initWithModule:@"[\w.]+"', entry))
    rows = len(re.findall(r'UIButton \*(\w+) = \[self settingsButtonWithTitle:', entry))

    methods = 0
    for name in os.listdir(RPC_DIR):
        if name.endswith(".m"):
            methods += len(re.findall(r'^\+ \(NSString \*\)', read(os.path.join(RPC_DIR, name)),
                                      re.M))

    universe = [line.strip() for line in
                read(os.path.join(REPO_ROOT, "tools", "sesame-operations.txt")).splitlines()
                if line.strip()]

    catalog = set()
    for name in os.listdir(RPC_DIR):
        if name.endswith(".m"):
            catalog.update(re.findall(r'///\s*MTop:\s*`([^`]+)`', read(os.path.join(RPC_DIR, name))))
    generated_ops = len([op for op in universe if op in catalog])

    coverage = coverage_numbers()
    covered_text = coverage.get("Covered (union)", "0")
    coverage_pct = coverage.get("Coverage", "0%")

    makefile = read(os.path.join(REPO_ROOT, "Makefile"))
    tests = len(re.findall(r'^\t(?:python3|sh) ', makefile, re.M))

    return {
        "modules": modules,
        "rows": rows,
        "methods": methods,
        "universe": len(universe),
        "generated_ops": generated_ops,
        "covered": covered_text,
        "coverage": coverage_pct,
        "tests": tests,
    }


def main():
    try:
        sys.stdout.reconfigure(encoding="utf-8", errors="replace")
    except Exception:  # noqa: BLE001
        pass

    real = reality()
    print("computed:", real)
    print()

    checks = []
    handover = read(os.path.join(DOCS, "HANDOVER.md"))
    checks.append(("HANDOVER module count",
                   f"| 移植过来的模块 | **{real['modules']} 个**", handover))
    checks.append(("HANDOVER generated methods",
                   f"{real['methods']} 个方法", handover))
    checks.append(("HANDOVER coverage",
                   f"（**{real['coverage']}**）", handover))
    checks.append(("HANDOVER test scripts",
                   f"**{real['tests']} 个测试脚本**", handover))

    porting = read(os.path.join(DOCS, "PORTING.md"))
    checks.append(("PORTING coverage line",
                   f"{real['generated_ops'] + 6} / {real['universe']}", porting))

    verify = read(os.path.join(DOCS, "VERIFY.md"))
    checks.append(("VERIFY installed line",
                   f"installed: {real['modules']} module(s)", verify))
    checks.append(("VERIFY module-count row",
                   f"| `{real['modules']} module(s)` |", verify))

    problems = []
    for label, needle, doc in checks:
        if needle not in doc:
            problems.append(f"{label}: doc does not contain {needle!r}")

    if problems:
        print("FAIL: docs disagree with the sources\n")
        for problem in problems:
            print("  " + problem)
        return 1

    print(f"ok: {len(checks)} documented numbers match the sources")
    return 0


if __name__ == "__main__":
    sys.exit(main())
