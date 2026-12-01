"""Self-test: prove tools/verify_generated.py actually detects duplicate symbols.

A checker that never fires is worse than no checker. This injects a duplicate
global constant into a generated file, runs the verifier, asserts it fails, and
then restores the file byte-exactly so the working tree stays clean.

Run from CI or by hand:

    python3 tools/selftest_verify.py
"""
import os
import re
import subprocess
import sys

REPO_ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
RPC_DIR = os.path.join(REPO_ROOT, "antforest", "Port", "Rpc")
VERIFIER = os.path.join(REPO_ROOT, "tools", "verify_generated.py")
VICTIM = os.path.join(RPC_DIR, "AFTestRpcCall.m")

DEF_RE = re.compile(r'^NSString\s*\*\s*const\s+(k[A-Za-z0-9_]+)\s*=', re.M)


def run_verifier():
    return subprocess.run([sys.executable, VERIFIER], capture_output=True, text=True)


def main():
    if not os.path.isfile(VICTIM):
        print("SKIP: AFTestRpcCall.m is missing")
        return 0

    # Pick any other generated file that defines a constant we can duplicate.
    name = None
    for candidate in sorted(os.listdir(RPC_DIR)):
        if not candidate.endswith(".m") or candidate == os.path.basename(VICTIM):
            continue
        with open(os.path.join(RPC_DIR, candidate), encoding="utf-8") as fh:
            match = DEF_RE.search(fh.read())
        if match:
            name = match.group(1)
            break
    if not name:
        print("SKIP: no generated file defines a constant to duplicate")
        return 0

    original = open(VICTIM, "rb").read()
    try:
        inject = ("\nNSString *const " + name + ' = @"dup";\n').encode()
        open(VICTIM, "wb").write(original + inject)
        result = run_verifier()
    finally:
        # Byte-exact restore: rewriting through a text codec would normalise line
        # endings and leave the working tree dirty.
        open(VICTIM, "wb").write(original)

    if result.returncode == 0:
        print("FAIL: verifier did not notice a duplicate global constant")
        return 1
    if "uniqueness" not in result.stdout:
        print("FAIL: verifier failed for an unrelated reason")
        print(result.stdout[-800:])
        return 1
    print(f"ok: verifier rejects duplicate constant {name}")

    clean = run_verifier()
    if clean.returncode != 0:
        print("FAIL: verifier still fails after restoring the file")
        print(clean.stdout[-800:])
        return 1
    print("ok: clean tree passes again")
    return 0


if __name__ == "__main__":
    sys.exit(main())
