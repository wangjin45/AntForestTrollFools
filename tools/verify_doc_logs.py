"""Check that the log strings quoted in docs/VERIFY.md actually exist in the code.

A verification checklist that quotes strings the code no longer prints is worse
than useless: it sends the tester looking for output that will never appear.
This extracts the fenced log snippets from the doc and asserts each line's
literal prefix appears somewhere under antforest/Port.
"""
import io
import os
import re
import sys

REPO = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
DOC = os.path.join(REPO, "docs", "VERIFY.md")
PORT = os.path.join(REPO, "antforest", "Port")


def load_sources():
    blob = []
    for base, _dirs, names in os.walk(PORT):
        for name in names:
            if name.endswith(".m"):
                blob.append(io.open(os.path.join(base, name), encoding="utf-8").read())
    return "\n".join(blob)


def main():
    try:
        sys.stdout.reconfigure(encoding="utf-8", errors="replace")
    except Exception:  # noqa: BLE001
        pass

    doc = io.open(DOC, encoding="utf-8").read()
    sources = load_sources()

    # Only inspect ```text fences: those are the ones presenting console output.
    fences = re.findall(r'```text\n(.*?)```', doc, re.S)

    checked = 0
    skipped = []
    problems = []
    for fence in fences:
        for raw in fence.splitlines():
            line = raw.strip()
            if not line:
                continue
            # Skip annotations and output that is intentionally schematic, but say
            # so: a silently skipped line is a line nobody is checking.
            if line.startswith("#") or line.startswith("..."):
                skipped.append((line, "annotation"))
                continue
            if "???" in line or line.endswith("..."):
                skipped.append((line, "schematic"))
                continue

            # Drop trailing "← explanation" annotations, then keep only the
            # literal prefix before the first rendered value (argument, bracket,
            # '#', placeholder letter or format specifier).
            line = re.split(r'[←]', line, maxsplit=1)[0].strip()
            literal = re.split(r'[\[（(<#%]|\b[NNXY]\b', line, maxsplit=1)[0].strip()
            literal = literal.rstrip("：:").strip()
            if len(literal) < 4:
                skipped.append((line, "too short to check"))
                continue
            checked += 1
            if literal not in sources:
                problems.append((line, literal))

    if problems:
        print(f"FAIL {len(problems)} quoted log line(s) not found in sources:")
        for line, literal in problems:
            print(f"  doc: {line}")
            print(f"  looked for: {literal!r}")
        return 1

    print(f"ok: {checked} quoted log lines verified against the sources"
          + (f" ({len(skipped)} line(s) skipped as schematic)" if skipped else ""))
    return 0


if __name__ == "__main__":
    sys.exit(main())
