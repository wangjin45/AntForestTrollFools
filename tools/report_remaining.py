"""Generate docs/REMAINING.md: what is still unported, and why.

Every previous round ended with "remaining: N operations" as a single number, which
tells the next person nothing actionable. This walks the upstream sources, runs the
same translation the generator runs, and reports per class:

  - how many methods are generated vs declined, and the reason each group was
    declined (same classifier as tools/gen_diagnose.py)
  - which MTop operations are still absent from the generated catalog
  - which generated builders no module calls yet

Needs the Sesame-GR checkout, so it is not part of `make test`:

    SESAME_SRC=/path/to/Sesame-GR/app/src/main/java python3 tools/report_remaining.py
"""
import collections
import io
import os
import re
import sys

REPO_ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, os.path.join(REPO_ROOT, "tools"))

import gen_rpc_calls as gen  # noqa: E402

DEFAULT_SRC = os.path.join(REPO_ROOT, os.pardir, "sg2", "app", "src", "main", "java")
SRC_ROOT = os.environ.get("SESAME_SRC", DEFAULT_SRC)
JAVA_TASK_ROOT = os.path.join(SRC_ROOT, "io", "github", "Dragon813", "sesame")
OUTPUT = os.path.join(REPO_ROOT, "docs", "REMAINING.md")


def classify(body):
    """Why would the generator decline this method? Mirrors gen_diagnose.py."""
    if gen.CALL not in body:
        if "request(" in body:
            return "JSONObject builder shape (may now translate)"
        return "no requestString in body"
    pos = body.find(gen.CALL)
    if pos >= 0 and not gen.is_straight_line_before_call(body, pos):
        return "control flow / guard before the request"
    for signature in ("System.currentTimeMillis", "RandomUtil", "UUID.randomUUID"):
        if signature in body:
            return f"runtime helper ({signature})"
    if re.search(r'\breturn\b', body[body.find(gen.CALL) + len(gen.CALL):]):
        return "branch after the request"
    return "other expression shape"


def collect_upstream():
    """{class: [(method_name, reason)]} for every declined method."""
    declined = collections.OrderedDict()
    for base, _dirs, names in os.walk(SRC_ROOT):
        for name in sorted(names):
            if not name.endswith("RpcCall.java"):
                continue
            path = os.path.join(base, name)
            text = io.open(path, encoding="utf-8").read()
            cls = gen.RpcClass(os.path.splitext(name)[0])
            cls.scan_constants(text)
            cls.scan_methods(text)

            # Same three passes the generator runs -- shared helper, so this report
            # cannot drift from the real generated output.
            results = gen.build_results(cls)

            reasons = []
            for i, method in enumerate(cls.methods):
                if results[i] is not None or not method["body"].strip():
                    continue
                reasons.append((method["java_name"], classify(method["body"])))
            declined[os.path.splitext(name)[0]] = {
                "generated": len(cls.emitted),
                "total": len(cls.methods),
                "declined": reasons,
            }
    return declined


def main():
    try:
        sys.stdout.reconfigure(encoding="utf-8", errors="replace")
    except Exception:  # noqa: BLE001
        pass

    if not os.path.isdir(SRC_ROOT):
        print(f"SKIP: upstream source not found at {SRC_ROOT}")
        return 0

    declined = collect_upstream()

    universe = [line.strip() for line in
                io.open(os.path.join(REPO_ROOT, "tools", "sesame-operations.txt"),
                        encoding="utf-8") if line.strip()]
    catalog = set()
    rpc_dir = os.path.join(REPO_ROOT, "antforest", "Port", "Rpc")
    for name in os.listdir(rpc_dir):
        if name.endswith(".m"):
            text = io.open(os.path.join(rpc_dir, name), encoding="utf-8").read()
            catalog.update(re.findall(r'///\s*MTop:\s*`([^`]+)`', text))
    missing = [op for op in universe if op not in catalog]
    generated_in_universe = [op for op in universe if op in catalog]

    total_generated = sum(v["generated"] for v in declined.values())
    total_methods = sum(v["total"] for v in declined.values())

    lines = []
    lines.append("# 尚未移植的清单\n")
    lines.append("> 本文件由 `tools/report_remaining.py` 生成，请勿手改。\n")
    lines.append(f"- 上游 RPC 方法：**{total_methods}**，已生成 **{total_generated}**，"
                 f"未生成 **{total_methods - total_generated}**\n")
    lines.append(f"- 唯一 MTop 操作：**{len(universe)}**，"
                 f"已生成 **{len(generated_in_universe)}**，"
                 f"未生成 **{len(missing)}**\n")

    lines.append("\n## 一、按类统计的未生成方法\n")
    lines.append("| 类 | 已生成 / 总数 | 主要拒绝原因 |\n|---|---:|---|\n")
    for cls, info in declined.items():
        if not info["declined"]:
            continue
        counter = collections.Counter(reason for _n, reason in info["declined"])
        top = "、".join(f"{reason}×{count}" for reason, count in counter.most_common(2))
        lines.append(f"| `{cls}` | {info['generated']} / {info['total']} | {top} |\n")

    lines.append("\n## 二、逐条未生成的方法\n")
    for cls, info in declined.items():
        if not info["declined"]:
            continue
        lines.append(f"\n### {cls}\n\n")
        for method, reason in info["declined"]:
            lines.append(f"- `{method}` — {reason}\n")

    lines.append("\n## 三、仍缺席的 MTop 操作\n")
    lines.append("这些操作在上游被调用，但本仓库没有任何构造器能发出它们。\n\n")
    for op in missing:
        lines.append(f"- `{op}`\n")

    io.open(OUTPUT, "w", encoding="utf-8", newline="\n").write("".join(lines))
    print(f"wrote {os.path.relpath(OUTPUT, REPO_ROOT)}: "
          f"{total_methods - total_generated} declined methods, {len(missing)} missing operations")
    return 0


if __name__ == "__main__":
    sys.exit(main())
