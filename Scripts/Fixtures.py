#!/usr/bin/env python3
"""Populate an empty, isolated directory for Scripts/verify-ui.sh."""
from datetime import datetime, timedelta
from pathlib import Path
import json
import os
import subprocess
import sys

root = Path(sys.argv[1]).resolve(strict=True)
if not root.is_dir() or list(root.iterdir()):
    sys.exit("An empty fixture directory is required")
base = root / "Projects 测试 $;(') &"
base.mkdir()
env = {k: v for k, v in os.environ.items() if not k.startswith("GIT_")}
env.update(GIT_CONFIG_GLOBAL="/dev/null", GIT_CONFIG_NOSYSTEM="1", GIT_TERMINAL_PROMPT="0")
now = datetime.now()
day = now.replace(hour=0, minute=0, second=0, microsecond=0)
counts = [3, 5, 4, 0, 0, 6, 2, 5, 7, 4, 0, 0, 5, 4, 6, 4, 3, 5, 0, 0, 2, 4, 3, 6, 2, 1, 5]
names = ["store-admin", "merchant-portal", "order-api", "delivery-app", "recipe-catalog"]
paths = [base / name for name in names]


def git(*args, date=None):
    child_env = env.copy()
    if date:
        stamp = date.astimezone().isoformat()
        child_env.update(GIT_AUTHOR_DATE=stamp, GIT_COMMITTER_DATE=stamp)
    return subprocess.run(["/usr/bin/git", "-c", "core.hooksPath=/dev/null",
                           "-c", "commit.gpgSign=false", *args], cwd=repo, env=child_env,
                          stdout=subprocess.PIPE, check=True, text=True).stdout.strip()


def write(name, text):
    path = repo / name
    path.parent.mkdir(exist_ok=True, parents=True)
    path.write_text(text + "\n", encoding="utf-8")


def commit(title, when):
    git("commit", "--allow-empty", "-q", "-m", title, date=when)


for index, repo in enumerate(paths):
    repo.mkdir()
    git("init", "-q", "-b", "main" if index else "develop", "--template=")
    git("config", "user.name", "Lin")
    git("config", "user.email", "lin@work.test" if index == 2 else "lin@example.test")
    if index == 4:
        git("config", "user.email", "")
        continue
    write("src/orders.ts", "export const pageSize = 20")
    write("README.md", "Local UI fixture")
    git("add", ".")
    if index:
        commit(f"feat: 新增列表页\n\n项目 {index}", now)
        if index == 2:
            write("src/orders.ts", "export const pageSize = 28")
            write("tests/search.ts", "test")
        continue
    git("commit", "-q", "-m", "chore: 初始化项目", "--author=Kai <kai@example.test>",
        date=day - timedelta(days=28))
    messages = ["feat: 新增门店选择", "fix: 修复导出文件名", "refactor: 简化查询条件",
                "style: 调整表格列宽", "fix: 补全状态展示", "test: 增加筛选测试", "feat: 增加订单统计"]
    today = [(9, 16, "feat: 补充场站筛选条件"), (11, 42, "style: 调整日志复制按钮位置"),
             (14, 8, "refactor: 优化订单查询参数"), (15, 21, "fix: 修复订单列表筛选异常"),
             (16, 32, "feat: 新增第三方订单号查询\n\n第一行说明\n第二行说明")]
    for idx, count in enumerate(counts):
        offset = len(counts) - 1 - idx
        date = day - timedelta(days=offset)
        for n in range(count):
            if offset == 0:
                hour, minute, message = today[n]
            elif offset == 1:
                hour, minute, message = 18, 4, messages[1]
            else:
                hour, minute, message = 9+n, 10+idx, messages[(idx+n) % len(messages)]
            commit(message, date.replace(hour=hour, minute=minute))
    git("switch", "-qc", "feature/order")
    write("src/order-id.ts", "export const orderId = 7")
    git("add", ".")
    commit("feat: 添加订单号快捷筛选", day.replace(hour=17, minute=30))
    git("switch", "-qc", "main", "develop")
    write("src/orders.ts", "export const pageSize = 50")
    git("add", ".")
    commit("fix: 调整订单分页上限", day.replace(hour=17, minute=45))
    git("switch", "-q", "develop")
    for ref in ["main", "develop"]:
        git("update-ref", "refs/remotes/origin/" + ref, ref)
    write("src/orders.ts", "export const pageSize = 30")
    write("src/filters.ts", "export const filter = 'paid'")
    git("add", "src/filters.ts")
    write("tests/订单筛选.spec.ts", "draft")

expected = [counts[-1], sum(counts[-1 - day.weekday():]), sum(counts[-day.day:])]
(root / "fixture.json").write_text(json.dumps({
    "paths": list(map(str, paths)), "overview": expected, "total": sum(counts),
}), encoding="utf-8")
(root / "Preview").mkdir()
