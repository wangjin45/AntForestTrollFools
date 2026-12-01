"""Verify that each `callOperation:@"OP"` matches the operation of the builder it pairs with.

Module code looks like:

    [self callOperation:@"com.alipay.antiep.receiveTaskAward"
            jsonRequest:[AFAntOceanRpcCall receiveTaskAwardWithSceneCode:s taskType:t]];

The operation name is typed by hand, the builder is generated. If the two drift
apart the request is sent to the wrong MTop operation -- a failure that looks
exactly like "the feature does nothing" on a device, and that no syntax or
selector check can see.

Writing the MerchantService module, 7 of 8 hand-typed operation names were wrong,
which is what this check exists to stop.

Not part of `make test`? It is: it needs only in-repo sources.
"""
import io
import os
import re
import sys

REPO_ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
PORT_DIR = os.path.join(REPO_ROOT, "antforest", "Port")
RPC_DIR = os.path.join(PORT_DIR, "Rpc")

CALL_RE = re.compile(
    r'callOperation:\s*@"([^"]+)"\s*jsonRequest:\s*\[\s*(AF\w+)\s+([A-Za-z_]\w*)',
    re.S)
MTop_RE = re.compile(r'///\s*MTop:\s*`([^`]+)`[^\n]*?ported from\s+`(\w+)\.(\w+)`')


def build_builder_map():
    """{className: {selector: operation}} from the generated catalog."""
    mapping = {}
    for name in sorted(os.listdir(RPC_DIR)):
        if not name.endswith(".m"):
            continue
        text = io.open(os.path.join(RPC_DIR, name), encoding="utf-8").read()
        cls = name[:-2]
        per_class = mapping.setdefault(cls, {})
        for match in MTop_RE.finditer(text):
            operation = match.group(1)
            # The selector follows immediately after the comment line.
            tail = text[match.end():match.end() + 400]
            sel = re.search(r'\+\s*\(NSString\s*\*\)\s*([A-Za-z_]\w*)', tail)
            if sel:
                per_class[sel.group(1)] = operation
    return mapping


def build_declared_selectors():
    """{className: {selector}} -- every builder declared in a generated header.

    Some builders carry no MTop comment of their own because they delegate to
    another builder of the same class; those cannot be verified against an
    operation name and are reported as unverifiable rather than as failures.
    """
    declared = {}
    for name in sorted(os.listdir(RPC_DIR)):
        if not name.endswith(".h"):
            continue
        text = io.open(os.path.join(RPC_DIR, name), encoding="utf-8").read()
        declared[name[:-2]] = set(re.findall(r'\+\s*\(NSString\s*\*\)\s*([A-Za-z_]\w*)', text))
    return declared


def main():
    try:
        sys.stdout.reconfigure(encoding="utf-8", errors="replace")
    except Exception:  # noqa: BLE001
        pass

    builders = build_builder_map()
    if not builders:
        print("FAIL: no generated builders found under", RPC_DIR)
        return 1

    universe_path = os.path.join(REPO_ROOT, "tools", "sesame-operations.txt")
    universe = {line.strip() for line in io.open(universe_path, encoding="utf-8")
                if line.strip()}

    problems = []
    unverifiable = 0
    checked = 0
    universe_checked = 0
    declared = build_declared_selectors()
    for name in sorted(os.listdir(PORT_DIR)):
        if not name.endswith(".m"):
            continue
        text = io.open(os.path.join(PORT_DIR, name), encoding="utf-8").read()

        # Secondary check: a hand-built body (`jsonRequest:someLocalVariable`) has no
        # builder to pair with, but its operation name must still exist upstream.
        # Without this, a typo in a hand-ported body is invisible -- which is exactly
        # the failure that produced 7 wrong names in the MerchantService module.
        for op_match in re.finditer(r'callOperation:\s*@"([^"]+)"', text):
            operation = op_match.group(1)
            universe_checked += 1
            if operation not in universe:
                line = text.count('\n', 0, op_match.start()) + 1
                problems.append(f"{name}:{line}  operation is not in the upstream "
                                f"universe: {operation}")

        for match in CALL_RE.finditer(text):
            operation, cls, selector = match.group(1), match.group(2), match.group(3)
            checked += 1
            line = text.count('\n', 0, match.start()) + 1
            expected = builders.get(cls, {}).get(selector)
            if expected is None:
                if selector in declared.get(cls, set()):
                    # Declared but delegating / comment-less: nothing to compare.
                    unverifiable += 1
                    continue
                problems.append(f"{name}:{line}  [{cls} {selector}] is not a generated builder")
            elif expected != operation:
                problems.append(
                    f"{name}:{line}  operation mismatch\n"
                    f"    typed : {operation}\n"
                    f"    actual: {expected}  (from {cls}.{selector})")

    if problems:
        print(f"FAIL: {len(problems)} callOperation pairing problem(s)\n")
        for problem in problems:
            print(" ", problem)
        return 1

    print(f"ok: {checked} callOperation sites match their generated builders"
          + (f" ({unverifiable} delegating builder(s) skipped)" if unverifiable else "")
          + f"; {universe_checked} operation names exist upstream")
    return 0


if __name__ == "__main__":
    sys.exit(main())
