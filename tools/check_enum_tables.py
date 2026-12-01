"""Compare the ported enum id/name tables against the Sesame-GR source.

Parallel-array enums are transcribed by hand, and if the id array and the name
array differ in length every lookup after the gap is silently mislabelled. This
checks the tables in AFOmegakoiTownTask.m against OmegakoiTown.java.

The upstream Java checkout is not vendored, so point SESAME_SRC at it:

    SESAME_SRC=/path/to/Sesame-GR/app/src/main/java python3 tools/check_enum_tables.py

Not part of `make test` for that reason.
"""
import io
import os
import re
import sys

REPO_ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
DEFAULT_SRC = os.path.join(REPO_ROOT, os.pardir, "sg2", "app", "src", "main", "java")
SRC_ROOT = os.environ.get("SESAME_SRC", DEFAULT_SRC)

JAVA = os.path.join(SRC_ROOT, "io", "github", "Dragon813", "sesame", "model",
                    "task", "omegakoiTown", "OmegakoiTown.java")
OBJC = os.path.join(REPO_ROOT, "antforest", "Port", "AFOmegakoiTownTask.m")


def java_enum(java, name):
    """Return (declared constants, name list) for one parallel array."""
    match = re.search(name + r'\s*=\s*\{(.*?)\}', java, re.S)
    if not match:
        return None, None
    names = re.findall(r'"([^"]*)"', match.group(1))

    # Constants live between `enum X {` and the terminating `;`; anything after
    # that (the array declaration, accessor methods) is not a constant.
    enum_start = java.rfind("enum ", 0, match.start())
    body = re.sub(r'//[^\n]*', '', java[enum_start:match.start()])
    brace = body.find('{')
    if brace < 0:
        return [], names
    tail = body[brace + 1:]
    semicolon = tail.find(';')
    if semicolon >= 0:
        tail = tail[:semicolon]

    ids = [token for token in re.split(r'[,\s{}]+', tail)
           if re.fullmatch(r'[A-Za-z_]\w*', token)]
    return ids, names


def objc_arrays(objc, ids_fn, names_fn):
    def grab(fn):
        match = re.search(r'static NSArray<NSString \*> \*' + fn + r'\(void\) \{(.*?)\n\}',
                          objc, re.S)
        return re.findall(r'@"([^"]*)"', match.group(1)) if match else None
    return grab(ids_fn), grab(names_fn)


def main():
    try:
        sys.stdout.reconfigure(encoding="utf-8", errors="replace")
    except Exception:  # noqa: BLE001
        pass

    if not os.path.isfile(JAVA):
        print(f"SKIP: upstream source not found at {JAVA}\n"
              f"      set SESAME_SRC to the Sesame-GR java directory")
        return 0

    java = io.open(JAVA, encoding="utf-8").read()
    objc = io.open(OBJC, encoding="utf-8").read()
    problems = []

    for label, enum_array, ids_fn, names_fn in (
            ("RewardType", "rewardNames", "AFKoiRewardIds", "AFKoiRewardNames"),
            ("HouseType", "houseNames", "AFKoiHouseIds", "AFKoiHouseNames")):
        jids, jnames = java_enum(java, enum_array)
        oids, onames = objc_arrays(objc, ids_fn, names_fn)
        if not jids or not oids:
            problems.append(f"{label}: could not parse one side")
            continue
        print(f"{label:11} java ids={len(jids):3} names={len(jnames):3} | "
              f"objc ids={len(oids):3} names={len(onames or []):3}")
        if jids != oids:
            problems.append(f"{label}: id list differs from the Java enum order")
        if jnames != onames:
            problems.append(f"{label}: name list differs from the Java array")

    if problems:
        for problem in problems:
            print("FAIL", problem)
        return 1
    print("ok: ported enum tables match the Java source")
    return 0


if __name__ == "__main__":
    sys.exit(main())
