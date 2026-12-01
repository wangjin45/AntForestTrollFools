"""Static checks on the generated RPC catalog that a parser cannot catch.

tree-sitter proves the files are syntactically valid. It does not prove they
would compile, so this script checks the specific ways generated ObjC breaks:

  1. duplicate selectors inside one class        -> "duplicate declaration"
  2. [self ...] calls with no matching method    -> "no visible @interface"
  3. kXxx_YYY constants used but not declared    -> "use of undeclared identifier"
  4. ObjC reserved words used as parameter names -> syntax errors
  5. extern constants declared but never defined -> link error
"""
import io
import os
import re
import sys

REPO_ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
RPC_DIR = os.path.join(REPO_ROOT, "antforest", "Port", "Rpc")

RESERVED = {
    "id", "self", "super", "nil", "Nil", "SEL", "IMP", "BOOL", "Class",
    "int", "long", "short", "char", "float", "double", "signed", "unsigned",
    "void", "const", "static", "extern", "register", "auto", "volatile",
    "struct", "union", "enum", "typedef", "sizeof", "return", "if", "else",
    "for", "while", "do", "switch", "case", "default", "break", "continue",
    "goto", "inline", "restrict", "in", "out", "bycopy", "byref", "oneway",
}

DECL_RE = re.compile(r'^\+\s*\(NSString\s*\*\)\s*(.+?);\s*$', re.M)
IMPL_RE = re.compile(r'^\+\s*\(NSString\s*\*\)\s*(.+?)\s*\{\s*$', re.M)
SELF_CALL_RE = re.compile(r'\[self\s+([^\]\[]+?)\]')
# Generated constants are named `k<ClassName>_<UPPER_CASE>`, so require the
# underscore + uppercase tail. Without that, ordinary words like
# "kuaidivitality" inside JSON payloads match and produce false positives.
CONST_USE_RE = re.compile(r'\bk[A-Za-z0-9]*_[A-Z][A-Z0-9_]*\b')
CONST_DECL_RE = re.compile(r'extern\s+NSString\s*\*\s*const\s+(k[A-Za-z0-9]*_[A-Z][A-Z0-9_]*)\s*;')
CONST_DEF_RE = re.compile(r'^NSString\s*\*\s*const\s+(k[A-Za-z0-9]*_[A-Z][A-Z0-9_]*)\s*=', re.M)
OBJC_STRING_RE = re.compile(r'@"(?:[^"\\]|\\.)*"')


def bare_selector(signature):
    """`fooWithBar:(NSString *)bar baz:(NSInteger)n` -> `fooWithBar:baz:`.

    Types contain no colons, so splitting on ':' yields one part per parameter
    plus a leading part. The label for parameter k (k >= 1) is the last
    identifier of part k, which is the parameter name that precedes that colon.
    """
    sig = signature.strip()
    parts = sig.split(":")
    if len(parts) <= 1:
        return sig
    labels = [parts[0].strip()]
    for k in range(1, len(parts) - 1):
        ids = re.findall(r'[A-Za-z_]\w*', parts[k])
        labels.append(ids[-1] if ids else "")
    return ":".join(labels)


def check_class(base):
    hpath = os.path.join(RPC_DIR, base + ".h")
    mpath = os.path.join(RPC_DIR, base + ".m")
    problems = []

    header = io.open(hpath, encoding="utf-8").read()
    impl = io.open(mpath, encoding="utf-8").read()

    decls = DECL_RE.findall(header)
    impls = IMPL_RE.findall(impl)

    # 1. duplicate selectors
    seen = {}
    for sig in decls:
        bs = bare_selector(sig)
        seen.setdefault(bs, 0)
        seen[bs] += 1
    for bs, n in seen.items():
        if n > 1:
            problems.append(f"duplicate selector in header: {bs} x{n}")

    impl_seen = {}
    for sig in impls:
        bs = bare_selector(sig)
        impl_seen.setdefault(bs, 0)
        impl_seen[bs] += 1
    for bs, n in impl_seen.items():
        if n > 1:
            problems.append(f"duplicate selector in impl: {bs} x{n}")

    # declared == implemented
    for bs in seen:
        if bs not in impl_seen:
            problems.append(f"declared but not implemented: {bs}")
    for bs in impl_seen:
        if bs not in seen:
            problems.append(f"implemented but not declared: {bs}")

    # 2. [self ...] targets exist
    for call in SELF_CALL_RE.findall(impl):
        target = bare_selector(call.strip())
        if target not in seen:
            problems.append(f"[self {call.strip()[:50]}] has no matching method")

    # 3/5. constants
    declared_consts = set(CONST_DECL_RE.findall(header))
    defined_consts = set(CONST_DEF_RE.findall(impl))
    # Scan code only: string literals are payload data, not identifier references.
    code_only = OBJC_STRING_RE.sub('@""', impl)
    used_consts = set(CONST_USE_RE.findall(code_only))
    for c in sorted(declared_consts - defined_consts):
        problems.append(f"extern constant never defined: {c}")
    for c in sorted(defined_consts - declared_consts):
        problems.append(f"constant defined but not declared: {c}")
    for c in sorted(used_consts - declared_consts - defined_consts):
        problems.append(f"constant used but undeclared: {c}")

    # 4. reserved parameter names
    for sig in impls:
        for pname in re.findall(r'\)\s*([A-Za-z_]\w*)\s*$', sig):
            pass
        # parameters look like `label:(Type)name`
        for pname in re.findall(r'\([^)]*\)\s*([A-Za-z_]\w*)', sig):
            if pname in RESERVED:
                problems.append(f"reserved word used as parameter: {pname} in {sig[:60]}")

    return problems


def main():
    bases = sorted({os.path.splitext(f)[0]
                    for f in os.listdir(RPC_DIR) if f.endswith(".m")})
    total = 0
    for base in bases:
        problems = check_class(base)
        if problems:
            total += len(problems)
            print(f"FAIL {base}")
            for p in problems[:10]:
                print("      ", p)
            if len(problems) > 10:
                print(f"       ... {len(problems) - 10} more")
        else:
            print(f"ok   {base}")

    # Link-time check: every generated constant is a file-scope definition, so a
    # name reused by two classes would be a duplicate symbol at link time. The
    # per-class name derived from the Java class name should keep these unique,
    # but assert it rather than assume.
    owners = {}
    duplicates = []
    for base in bases:
        impl = io.open(os.path.join(RPC_DIR, base + ".m"), encoding="utf-8").read()
        for name in CONST_DEF_RE.findall(impl):
            if name in owners:
                duplicates.append(f"constant {name} defined in both {owners[name]} and {base}")
            else:
                owners[name] = base

    if duplicates:
        total += len(duplicates)
        print("FAIL global constant uniqueness")
        for d in duplicates[:10]:
            print("      ", d)
    else:
        print(f"ok   global constant uniqueness ({len(owners)} symbols)")

    print()
    print(f"{len(bases)} classes checked, {total} problem(s)")
    return 1 if total else 0


if __name__ == "__main__":
    sys.exit(main())
