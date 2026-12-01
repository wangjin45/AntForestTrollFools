"""Verify the hand-typed glue strings that silently break a module's controls.

A module's on/off switch only works if three separately-typed strings agree:

    AFAntSportsTask.m      [super initWithIdentifier:@"antSports" ...]   <- who I am
    PortEntry.m            [[AFConfig alloc] initWithModule:@"antSports"]<- which switch row
    PortEntry.m            [AFPortBootstrap setModule:@"antSports" ...]  <- what the toggle writes

and a sub-feature switch only works if the field name declared for the settings
panel is the same one the module reads back:

    [self declareField:[AFField boolField:@"autoReceive" ...]]   (declared)
    [self.config boolForKey:@"autoReceive"]                      (read)

Any drift in either pair produces a switch that flips but changes nothing -- and
no syntax, selector, or operation-name check can see it.
"""
import io
import os
import re
import sys

REPO_ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
PORT_DIR = os.path.join(REPO_ROOT, "antforest", "Port")
PORT_ENTRY = os.path.join(REPO_ROOT, "PortEntry.m")
BOOTSTRAP = os.path.join(PORT_DIR, "AFPortBootstrap.m")

IDENTIFIER_RE = re.compile(r'initWithIdentifier:\s*@"([\w.]+)"')
SET_MODULE_RE = re.compile(r'setModule:\s*@"([\w.]+)"')
CONFIG_MODULE_RE = re.compile(r'initWithModule:\s*@"([\w.]+)"')

# declareField:[AFField <kind>Field:@"name" ...]
DECLARE_RE = re.compile(r'\[AFField\s+(\w+)Field:\s*@"([\w.]+)"')
# [self.config boolForKey:@"name"] / stringForKey: / integerForKey: / timeForKey:
READ_RE = re.compile(r'self\.config\s+(\w+)ForKey:\s*@"([\w.]+)"')

# The base class owns this one; it is never declared as a module field.
BUILTIN_KEYS = {"enabled"}

# Camel-case kind names used by AFField vs the accessor names used when reading.
KIND_ALIASES = {
    "bool": {"bool"},
    "integer": {"integer"},
    "string": {"string"},
    "choice": {"string"},
    "timeOfDay": {"time"},
}


def read(path):
    if not os.path.isfile(path):
        return None
    return io.open(path, encoding="utf-8").read()


def main():
    try:
        sys.stdout.reconfigure(encoding="utf-8", errors="replace")
    except Exception:  # noqa: BLE001
        pass

    problems = []

    # ---- module identity -------------------------------------------------
    module_ids = {}          # identifier -> file
    for name in sorted(os.listdir(PORT_DIR)):
        if not name.endswith("Task.m"):
            continue
        text = read(os.path.join(PORT_DIR, name)) or ""
        for match in IDENTIFIER_RE.finditer(text):
            module_ids.setdefault(match.group(1), name)

    entry = read(PORT_ENTRY) or ""
    bootstrap = read(BOOTSTRAP) or ""

    toggled = set(SET_MODULE_RE.findall(entry))
    configured = set(CONFIG_MODULE_RE.findall(entry))
    registered = set(re.findall(r'registerModule:\[(AF\w+Task)\s+task\]', bootstrap))

    for identifier, filename in sorted(module_ids.items()):
        if identifier not in toggled:
            problems.append(f"[{identifier}] declared in {filename} but no "
                            f"setModule:@\"{identifier}\" in PortEntry.m "
                            f"-- its switch writes nowhere")
        if identifier not in configured:
            problems.append(f"[{identifier}] declared in {filename} but PortEntry.m "
                            f"has no initWithModule:@\"{identifier}\" -- its switch "
                            f"shows the wrong state")

    for identifier in sorted(toggled - set(module_ids)):
        problems.append(f"PortEntry.m toggles \"{identifier}\" but no module "
                        f"declares that identifier")
    for identifier in sorted(configured - set(module_ids)):
        problems.append(f"PortEntry.m configures \"{identifier}\" but no module "
                        f"declares that identifier")

    # ---- config field names ---------------------------------------------
    declared_total = 0
    read_total = 0
    for name in sorted(os.listdir(PORT_DIR)):
        if not name.endswith(".m"):
            continue
        text = read(os.path.join(PORT_DIR, name)) or ""
        declared = {}
        for match in DECLARE_RE.finditer(text):
            kind, key = match.group(1), match.group(2)
            declared[key] = kind
        declared_total += len(declared)

        for match in READ_RE.finditer(text):
            accessor, key = match.group(1), match.group(2)
            read_total += 1
            if key in BUILTIN_KEYS:
                continue
            if key not in declared:
                line = text.count('\n', 0, match.start()) + 1
                problems.append(f"{name}:{line} reads config key \"{key}\" that the "
                                f"module never declares")
                continue
            allowed = KIND_ALIASES.get(declared[key], {declared[key]})
            if accessor not in allowed:
                line = text.count('\n', 0, match.start()) + 1
                problems.append(f"{name}:{line} reads \"{key}\" as {accessor} but it "
                                f"is declared as a {declared[key]} field")

        # A field shown in the settings panel but never read is a switch that
        # flips and changes nothing.
        read_keys = {m.group(2) for m in READ_RE.finditer(text)}
        for key in sorted(set(declared) - read_keys - BUILTIN_KEYS):
            problems.append(f"{name} declares config field \"{key}\" that nothing "
                            f"in the module ever reads")

    if problems:
        print(f"FAIL: {len(problems)} module glue problem(s)\n")
        for problem in problems:
            print("  " + problem)
        return 1

    print(f"ok: {len(module_ids)} module identifiers agree across bootstrap / panel, "
          f"and {read_total} config reads match {declared_total} declared fields")
    return 0


if __name__ == "__main__":
    sys.exit(main())
