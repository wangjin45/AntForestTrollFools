"""Check `[self addLog:@"fmt", args...]` format specifiers against the argument shapes.

AFTaskModule's `addLog:` is a plain variadic method without NS_FORMAT_FUNCTION, so
clang does not check it. A wrong specifier is therefore not a compile error -- it is a
runtime crash or garbage output, and every other check in this repo is blind to it.

Three things are checked, all high-confidence:
  1. the number of format specifiers differs from the number of arguments
  2. a `%@` argument is a cast expression like `(long)x`
  3. an integer specifier is fed a string literal or an `@"..."` expression

Deliberately not attempted: inferring the type of arbitrary expressions. Anything that
would need real type inference is left alone rather than guessed at.
"""
import io
import os
import re
import sys

REPO_ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
PORT_DIR = os.path.join(REPO_ROOT, "antforest", "Port")

SPEC_RE = re.compile(r'%(?:%|@|[-+ 0#]*\d*(?:\.\d+)?(?:hh|h|ll|l|z|t|j)?[diouxXfFeEgGaAcsp])')
CALL_START = "[self addLog:"


def find_calls(text):
    """Yield (format_string, [arg, ...], offset) for each addLog: call."""
    index = 0
    while True:
        start = text.find(CALL_START, index)
        if start < 0:
            return
        index = start + len(CALL_START)

        match = re.match(r'\s*@"((?:[^"\\]|\\.)*)"', text[index:])
        if not match:
            continue
        fmt = match.group(1)
        index += match.end()

        # The separator comma right after the literal is not an argument.
        while index < len(text) and text[index] in " \t\r\n":
            index += 1
        if index < len(text) and text[index] == ",":
            index += 1

        depth = 0
        current = []
        args = []
        while index < len(text):
            ch = text[index]
            if ch in "([{":
                depth += 1
            elif ch in ")]}":
                if depth == 0:
                    break
                depth -= 1
            elif ch == "," and depth == 0:
                args.append("".join(current).strip())
                current = []
                index += 1
                continue
            current.append(ch)
            index += 1
        tail = "".join(current).strip()
        if tail:
            args.append(tail)

        yield fmt, args, start


def main():
    try:
        sys.stdout.reconfigure(encoding="utf-8", errors="replace")
    except Exception:  # noqa: BLE001
        pass

    problems = []
    checked = 0

    for name in sorted(os.listdir(PORT_DIR)):
        if not name.endswith(".m"):
            continue
        text = io.open(os.path.join(PORT_DIR, name), encoding="utf-8").read()

        for fmt, args, offset in find_calls(text):
            line = text.count("\n", 0, offset) + 1
            specs = [spec for spec in SPEC_RE.findall(fmt) if spec != "%%"]
            checked += 1

            if len(args) != len(specs):
                problems.append(
                    f"{name}:{line} {len(specs)} specifier(s) but {len(args)} argument(s): {fmt}")
                continue

            for spec, arg in zip(specs, args):
                if spec == "%@":
                    if arg.startswith("(") and not arg.startswith("(NSString"):
                        problems.append(f"{name}:{line} %@ fed a cast expression: {arg}")
                elif spec[-1] in "diouxX":
                    if arg.startswith('@"') or arg.startswith("@("):
                        problems.append(f"{name}:{line} {spec} fed an object: {arg}")

    if problems:
        print(f"FAIL: {len(problems)} addLog format problem(s)\n")
        for problem in problems:
            print("  " + problem)
        return 1

    print(f"ok: {checked} addLog format strings agree with their arguments")
    return 0


if __name__ == "__main__":
    sys.exit(main())
