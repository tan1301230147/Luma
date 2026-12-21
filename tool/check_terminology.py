"""Check Chinese provider terminology without renaming persisted identifiers."""
from pathlib import Path

root = Path(__file__).resolve().parents[1]
files = [root / "AGENTS.md", root / "README.md", root / "config.example.json"]
for folder, pattern in (("lib", "*.dart"), ("docs", "*.md")):
    files.extend((root / folder).rglob(pattern))

obsolete = ("网" + "关", "網" + "關")
errors = 0
for path in sorted(files):
    for number, line in enumerate(path.read_text(encoding="utf-8").splitlines(), 1):
        if any(word in line for word in obsolete):
            print(f"{path.relative_to(root)}:{number} 请统一使用「供应商」")
            errors += 1

print(f"检查 {len(files)} 个文件，发现 {errors} 处旧称")
raise SystemExit(int(errors > 0))
