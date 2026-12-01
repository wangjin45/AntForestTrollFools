"""Resolve class-level message sends in the port layer against declared methods.

Closest thing to a compile check available on this machine. It cannot catch type
mismatches, but it catches the common compile error of a mistyped or retired
selector -- which otherwise only shows up in the macOS CI build.

It handles the things that tripped up the first attempt:
  * multiple `@interface` blocks per header (parse each to its own `@end`)
  * declarations split across lines
  * private helpers declared in the `.m` class extension or defined inline
  * inheritance, so `addLog:` resolves for modules via AFTaskModule
  * nested message sends and string literals containing brackets

Usage: python tools/verify_module_refs.py
"""
import io
import os
import re
import sys

REPO_ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
PORT_DIR = os.path.join(REPO_ROOT, "antforest", "Port")
RPC_DIR = os.path.join(PORT_DIR, "Rpc")

# Methods every ObjC object responds to; never declared in project headers.
NSOBJECT_METHODS = {
    "alloc", "new", "init", "copy", "mutableCopy", "class", "self", "description",
    "debugDescription", "hash", "isEqual", "respondsToSelector", "isKindOfClass",
    "isMemberOfClass", "superclass", "retain", "release", "autorelease", "dealloc",
    "performSelector", "conformsToProtocol", "methodForSelector",
}

PAREN = re.compile(r'\([^()]*\)')


def strip_parens(text):
    prev = None
    while prev != text:
        prev = text
        text = PAREN.sub('', text)
    return text


def blank_nested_brackets(expr):
    """Replace nested `[...]` groups with spaces so only outer labels remain."""
    out = []
    depth = 0
    in_str = False
    esc = False
    for ch in expr:
        if in_str:
            if esc:
                esc = False
            elif ch == '\\':
                esc = True
            elif ch == '"':
                in_str = False
            out.append(' ')
            continue
        if ch == '"':
            in_str = True
            out.append(' ')
            continue
        if ch == '[':
            depth += 1
            out.append(' ')
        elif ch == ']':
            depth -= 1
            out.append(' ')
        elif depth > 0:
            out.append(' ')
        else:
            out.append(ch)
    return ''.join(out)


def selector_of(decl):
    """`- (void)call:a withB:(int)b` -> `call:withB:`; `- (void)ping` -> `ping`."""
    body = strip_parens(decl)
    # Require the colon to immediately follow the identifier: a ternary such as
    # `cond ? a : b` has a space before its colon and must not look like a label.
    labels = re.findall(r'([A-Za-z_]\w*):', body)
    if labels:
        return ":".join(labels) + ":"
    bare = re.search(r'([A-Za-z_]\w*)', body)
    return bare.group(1) if bare else ""


def collect_methods(text):
    """Collect selectors from declarations/definitions, joining wrapped lines."""
    found = {}
    pending = None
    for raw in text.splitlines():
        line = raw.strip()
        if not line or line.startswith("//") or line.startswith("/*"):
            continue
        if pending is not None:
            pending += " " + line
            if ';' in line or line.endswith('{'):
                sel = selector_of(re.split(r'[;{]', pending, maxsplit=1)[0][1:])
                if sel:
                    found.setdefault(sel, 'instance')
                pending = None
            continue
        if line.startswith('+') or line.startswith('-'):
            # `NS_UNAVAILABLE` marks a declaration that deliberately has no
            # implementation (e.g. `- (instancetype)init NS_UNAVAILABLE;`).
            if 'NS_UNAVAILABLE' in line:
                pending = None
                continue
            kind = 'class' if line.startswith('+') else 'instance'
            if ';' in line or line.endswith('{'):
                sel = selector_of(re.split(r'[;{]', line, maxsplit=1)[0][1:])
                if sel:
                    found[sel] = kind
            else:
                pending = line
    return found


def collect_definitions(text):
    """Return {selector: count} for methods *defined* in a .m (body opened with `{`).

    Declarations inside a class extension end with `;` and must not count. The
    count is kept so two definitions of the same selector in one class -- a hard
    compile error that no parser in this toolchain reports -- can be flagged.
    """
    found = {}
    pending = None
    for raw in text.splitlines():
        line = raw.strip()
        if not line or line.startswith("//") or line.startswith("/*"):
            continue
        if pending is not None:
            pending += " " + line
            if ';' in line and not line.endswith('{'):
                pending = None          # declaration, not a definition
            elif line.endswith('{'):
                sel = selector_of(re.split(r'[;{]', pending, maxsplit=1)[0][1:])
                if sel:
                    found[sel] = found.get(sel, 0) + 1
                pending = None
            continue
        if line.startswith('+') or line.startswith('-'):
            if line.endswith('{'):
                sel = selector_of(re.split(r'[;{]', line, maxsplit=1)[0][1:])
                if sel:
                    found[sel] = found.get(sel, 0) + 1
            elif ';' not in line:
                pending = line
    return found


def parse_header(path):
    """Yield (class, superclass, methods) for every @interface in the file."""
    text = io.open(path, encoding="utf-8").read()
    out = []
    for match in re.finditer(r'@interface\s+(AF\w+)\s*(?::\s*(\w+))?', text):
        cls, sup = match.group(1), match.group(2)
        end = text.find("@end", match.end())
        block = text[match.start():end if end > 0 else len(text)]
        # Skip the @interface line itself so its name is not mistaken for a decl.
        body = block[block.find('\n'):] if '\n' in block else ''
        out.append((cls, sup, collect_methods(body)))
    return out


def parse_impl_blocks(path):
    """Yield (class, all_methods, definitions) for every @implementation block.

    A .m may host several classes (AFConfig.m defines AFField, AFConfig and
    AFDailyLedger), so taking only the first block would misattribute every
    method of the later classes and report them as undefined.
    """
    text = io.open(path, encoding="utf-8").read()
    blocks = []

    # Class extensions (`@interface Foo ()`) declare private helpers that the
    # @implementation then defines; collect them under Foo as well.
    for match in re.finditer(r'@interface\s+([A-Za-z_]\w*)\s*\(', text):
        end = text.find("@end", match.end())
        block = text[match.start():end if end > 0 else len(text)]
        blocks.append((match.group(1), collect_methods(block), {}))

    for match in re.finditer(r'@implementation\s+([A-Za-z_]\w*)', text):
        end = text.find("@end", match.end())
        block = text[match.start():end if end > 0 else len(text)]
        blocks.append((match.group(1), collect_methods(block), collect_definitions(block)))
    return blocks


def build_symbol_table():
    classes = {}
    declared = {}          # class -> selectors declared in its own header

    impl_files = []        # (display name, path) of every .m to index
    for directory in (PORT_DIR, RPC_DIR):
        if not os.path.isdir(directory):
            continue
        for name in sorted(os.listdir(directory)):
            if name.endswith(".m"):
                impl_files.append((name, os.path.join(directory, name)))
    root_entry = os.path.join(REPO_ROOT, "PortEntry.m")
    if os.path.isfile(root_entry):
        impl_files.append(("PortEntry.m", root_entry))

    for directory in (PORT_DIR, RPC_DIR):
        if not os.path.isdir(directory):
            continue
        for name in sorted(os.listdir(directory)):
            if not name.endswith(".h"):
                continue
            for cls, sup, methods in parse_header(os.path.join(directory, name)):
                entry = classes.setdefault(cls, {"super": None, "methods": {}})
                if sup:
                    entry["super"] = sup
                entry["methods"].update(methods)
                declared.setdefault(cls, set()).update(methods)
    # Pull in methods declared/defined only in each .m, and record definitions.
    definitions = {}
    for _display, path in impl_files:
        raw = io.open(path, encoding="utf-8").read()
        # Classes declared and implemented in a .m carry their superclass in the
        # file's own @interface line, not in a header.
        for decl in re.finditer(r'@interface\s+([A-Za-z_]\w*)\s*:\s*([A-Za-z_]\w*)', raw):
            entry = classes.setdefault(decl.group(1), {"super": None, "methods": {}})
            if not entry["super"]:
                entry["super"] = decl.group(2)
        for cls, methods, defs in parse_impl_blocks(path):
            entry = classes.setdefault(cls, {"super": None, "methods": {}})
            for sel, kind in methods.items():
                entry["methods"].setdefault(sel, kind)
            bucket = definitions.setdefault(cls, {})
            for sel, count in defs.items():
                bucket[sel] = bucket.get(sel, 0) + count
    return classes, declared, definitions


def resolves(classes, cls, selector, depth=0):
    if selector in NSOBJECT_METHODS:
        return True
    if depth > 8 or cls not in classes:
        return False
    info = classes[cls]
    if selector in info["methods"]:
        return True
    sup = info["super"]
    if sup:
        if sup in classes:
            return resolves(classes, sup, selector, depth + 1)
        if sup == "NSObject":
            # NSObject's own methods are already handled by the NSOBJECT_METHODS
            # short-circuit above. Anything else is genuinely undefined -- treating
            # NSObject like a UIKit base class would hide real typos such as calling
            # a factory with the wrong number of labels.
            return False
        # An external base class (UIViewController, ...) provides methods we cannot
        # enumerate; assume it satisfies the selector rather than reporting every
        # inherited UIKit call as unresolved.
        return True
    return False


def iter_bracket_matches(text):
    """Yield (contents, start_offset) for every outermost `[...]`.

    The offset lets the caller attribute the send to the enclosing
    @implementation block, which matters for files that host several classes.
    """
    i = 0
    n = len(text)
    while i < n:
        ch = text[i]
        if ch == '"':
            i += 1
            while i < n:
                if text[i] == '\\':
                    i += 2
                    continue
                if text[i] == '"':
                    i += 1
                    break
                i += 1
            continue
        if ch == '[':
            depth = 0
            j = i
            in_str = False
            esc = False
            while j < n:
                c = text[j]
                if in_str:
                    if esc:
                        esc = False
                    elif c == '\\':
                        esc = True
                    elif c == '"':
                        in_str = False
                elif c == '"':
                    in_str = True
                elif c == '[':
                    depth += 1
                elif c == ']':
                    depth -= 1
                    if depth == 0:
                        break
                j += 1
            yield text[i + 1:j], i
            # Advance by one, not past the closing bracket: nested sends like
            # `[self declareField:[AFField boolField:...]]` must be checked too,
            # and skipping to j+1 silently exempted every one of them.
            i += 1
            continue
        i += 1


def main():
    try:
        sys.stdout.reconfigure(encoding="utf-8", errors="replace")
    except Exception:  # noqa: BLE001
        pass

    classes, declared, definitions = build_symbol_table()
    if not classes:
        print("FAIL: no AF* classes parsed from the headers")
        return 1

    problems = []
    checked = 0

    # Declared in a header but never defined anywhere -> undefined symbol at link
    # time if anything calls it. Properties are not `-`/`+` lines, so they do not
    # appear here and their synthesised accessors are not flagged.
    for cls, selectors in sorted(declared.items()):
        defined = definitions.get(cls, {})
        for selector in sorted(selectors):
            if selector in defined:
                continue
            problems.append(f"{cls}: {selector} is declared but never defined "
                            f"(undefined symbol if called)")

    # Two definitions of one selector in the same class is a compile error that
    # tree-sitter does not report.
    for cls, defs in sorted(definitions.items()):
        for selector, count in sorted(defs.items()):
            if count > 1:
                problems.append(f"{cls}: {selector} is defined {count} times")

    # Scan both the hand-written modules and the generated catalog: generated
    # methods now call sibling helpers (`[self getUniqueId]`), so a stale helper
    # reference there is just as fatal.
    scan_targets = []
    for directory in (PORT_DIR, RPC_DIR):
        if not os.path.isdir(directory):
            continue
        for name in sorted(os.listdir(directory)):
            if name.endswith(".m"):
                scan_targets.append((name, os.path.join(directory, name)))
    # PortEntry.m lives at the repo root and is edited often; include it so its
    # classes get the same duplicate/undefined checks. AntForestManager.m is left
    # out deliberately: it is machine-assisted and full of UIKit idioms the
    # resolver would have to model.
    root_entry = os.path.join(REPO_ROOT, "PortEntry.m")
    if os.path.isfile(root_entry):
        scan_targets.append(("PortEntry.m", root_entry))

    for name, path in scan_targets:
        text = io.open(path, encoding="utf-8").read()

        # Attribute each call site to the @implementation block that contains it;
        # a .m may host several classes.
        blocks = []
        for match in re.finditer(r'@implementation\s+([A-Za-z_]\w*)', text):
            end = text.find("@end", match.end())
            blocks.append((match.start(), end if end > 0 else len(text), match.group(1)))

        def owner_of(position):
            for start, end, cls in blocks:
                if start <= position < end:
                    return cls
            return None

        for expr_match in iter_bracket_matches(text):
            expr, position = expr_match
            flat = blank_nested_brackets(strip_parens(expr)).strip()
            if not flat:
                continue
            head = flat.split(None, 1)
            receiver = head[0]
            rest = head[1] if len(head) > 1 else ""

            if receiver in classes:
                target = receiver
            elif receiver == "self":
                target = owner_of(position)
                if target is None:
                    continue
            else:
                continue

            labels = re.findall(r'([A-Za-z_]\w*):', rest)
            if labels:
                selector = ":".join(labels) + ":"
            else:
                bare = re.match(r'([A-Za-z_]\w*)', rest)
                if not bare:
                    continue
                selector = bare.group(1)

            checked += 1
            if not resolves(classes, target, selector):
                problems.append(f"{name}: [{receiver} {selector}] does not resolve "
                                f"against {target}")

    if problems:
        seen = []
        for problem in problems:
            if problem in seen:
                continue
            seen.append(problem)
            print("FAIL", problem)
            if len(seen) >= 25:
                print("... more suppressed")
                break
        return 1

    print(f"ok: {checked} message sends resolve ({len(classes)} classes indexed)")
    return 0


if __name__ == "__main__":
    sys.exit(main())
