"""Structural audit of the settings panel in PortEntry.m.

Every ported module adds a row here by hand, and this file has already produced two
real bugs: a duplicate local variable name (compile error) and a global rename that
rewired the wrong row's addSubview (silent, wrong UI). Neither is caught by syntax
parsing or selector resolution, because both are legal code.

This checks the shape instead:
  - every module row declares its button and switch exactly once
  - every declared row is added to contentView exactly once
  - every row has leading/trailing/height constraints and a switch constraint
  - exactly one row is pinned to contentView.bottomAnchor
  - toggle method count matches module row count
"""
import collections
import io
import os
import re
import sys

REPO_ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
ENTRY = os.path.join(REPO_ROOT, "PortEntry.m")

# UIButton *name = [self settingsButtonWithTitle:...];  -> a settings row
ROW_RE = re.compile(r'UIButton \*(\w+) = \[self settingsButtonWithTitle:')
# [[AFConfig alloc] initWithModule:@"id"] inside the row's switch line
SWITCH_RE = re.compile(
    r'UISwitch \*(\w+) = .*?initWithModule:@"([\w.]+)".*?\[(\w+) addSubview:(\w+)\];')
TOGGLE_RE = re.compile(r'^- \(void\)(toggle\w+):\(UISwitch \*\)sender', re.M)
ADDSUBVIEW_RE = re.compile(r'\[contentView addSubview:(\w+)\]')
BOTTOM_RE = re.compile(r'\[(\w+)\.bottomAnchor constraintEqualToAnchor:contentView\.bottomAnchor')


def method_body(text, name):
    """Return the body of `- (void)<name>:(UISwitch *)sender { ... }`, or None."""
    match = re.search(r'^- \(void\)' + re.escape(name) + r':\(UISwitch \*\)sender\s*\{',
                      text, re.M)
    if not match:
        return None
    depth = 0
    start = match.end() - 1
    for index in range(start, len(text)):
        if text[index] == '{':
            depth += 1
        elif text[index] == '}':
            depth -= 1
            if depth == 0:
                return text[start:index + 1]
    return None


def main():
    try:
        sys.stdout.reconfigure(encoding="utf-8", errors="replace")
    except Exception:  # noqa: BLE001
        pass

    text = io.open(ENTRY, encoding="utf-8").read()
    problems = []

    rows = ROW_RE.findall(text)
    dup_rows = [name for name, count in collections.Counter(rows).items() if count > 1]
    if dup_rows:
        problems.append(f"duplicate settings row variable(s): {dup_rows}")

    switches = SWITCH_RE.findall(text)
    row_switches = {}
    for switch_var, module_id, container, attached in switches:
        # The thing added must be this switch, into a declared row.
        if attached != switch_var:
            problems.append(f"{module_id}: adds {attached} but the switch is {switch_var}")
        if container not in rows:
            problems.append(f"{module_id}: switch added to {container}, which is not a settings row")
        row_switches.setdefault(container, []).append(module_id)
    for row, ids in row_switches.items():
        if len(ids) > 1:
            problems.append(f"row {row} hosts {len(ids)} switches: {ids}")

    # The switch's action must write the module the switch itself is bound to.
    # A toggle wired to the wrong id flips a different module -- legal code, wrong
    # behaviour, and invisible to every other check.
    for switch_var, module_id, _container, _attached in switches:
        for match in re.finditer(
                r'\[(\w+) addTarget:self action:@selector\((toggle\w+):\)', text):
            if match.group(1) != switch_var:
                continue
            method = match.group(2)
            body = method_body(text, method)
            if body is None:
                problems.append(f"{module_id}: no implementation for -{method}:")
                continue
            written = re.findall(r'setModule:@"([\w.]+)"', body)
            if not written:
                problems.append(f"{module_id}: -{method}: never calls setModule:")
            elif module_id not in written:
                problems.append(
                    f"{module_id}: -{method}: writes {written}, not the module its switch shows")
            break
        else:
            problems.append(f"{module_id}: switch {switch_var} has no toggle action")

    # Every row must be attached to contentView exactly once.
    attached = collections.Counter(ADDSUBVIEW_RE.findall(text))
    for row in rows:
        count = attached.get(row, 0)
        if count != 1:
            problems.append(f"row {row} is added to contentView {count} time(s), expected 1")

    # Every row needs the four edge constraints and a switch constraint.
    for row in rows:
        for anchor in ("topAnchor", "leadingAnchor", "trailingAnchor", "heightAnchor"):
            if f"[{row}.{anchor} constraint" not in text:
                problems.append(f"row {row} is missing a {anchor} constraint")

    # Every switch that is positioned in the panel must actually be declared. This
    # is the exact shape of the bug that broke the dylib build: the module's switch
    # (and its toggle) were deleted along with the module, but one constraint line
    # kept pointing at it -- `error: use of undeclared identifier
    # 'consumeGoldSwitch'`. Seven rows were in that state at once, and clang only
    # printed one of them, so the compiler is not a reliable net here.
    declared_switches = set(re.findall(r'UISwitch\s*\*\s*(\w+)\s*=', text))
    positioned = set(re.findall(r'\[(\w+Switch)\.\w+Anchor', text))
    for name in sorted(positioned - declared_switches):
        problems.append(f"{name} is constrained but never declared (compile error)")

    # A declared module switch also needs to be positioned, or it lands at (0,0).
    for switch_var in sorted({sw[0] for sw in switches}):
        if f"[{switch_var}.trailingAnchor" not in text:
            problems.append(f"switch {switch_var} is declared but has no trailing constraint")

    tops = len(BOTTOM_RE.findall(text))
    if tops != 1:
        problems.append(f"contentView.bottomAnchor is pinned by {tops} rows, expected exactly 1")

    # A module row needs both a setModule: call (what the toggle writes) and a
    # toggle method; count the setModule sites rather than every toggle in the file,
    # since the panel also has non-module toggles.
    set_modules = re.findall(r'setModule:@"([\w.]+)"', text)
    if len(set_modules) != len(row_switches):
        problems.append(f"{len(set_modules)} setModule: calls for {len(row_switches)} module rows")
    for module_id in sorted({mid for ids in row_switches.values() for mid in ids}):
        if module_id not in set_modules:
            problems.append(f"{module_id}: no setModule:@\"{module_id}\" anywhere in the panel")

    toggles = TOGGLE_RE.findall(text)
    if len(toggles) < len(row_switches):
        problems.append(f"{len(toggles)} toggle methods for {len(row_switches)} module rows")

    if problems:
        print(f"FAIL: {len(problems)} settings-panel problem(s)\n")
        for problem in problems:
            print("  " + problem)
        return 1

    print(f"ok: {len(rows)} settings rows wired ({len(row_switches)} module switches, "
          f"{len(toggles)} toggles, 1 bottom anchor)")
    return 0


if __name__ == "__main__":
    sys.exit(main())
