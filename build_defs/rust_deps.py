"""Group Reindeer's generated rules by kind while preserving each rule verbatim."""
from pathlib import Path

sections = {
    "http_archive": "# Archives",
    "alias": "# Aliases",
    "cargo.rust_binary": "# Binaries",
    "buildscript_run": "# Build scripts",
    "cargo.rust_library": "# Libraries",
}

path = Path("third_party/rust/BUCK")
# Reindeer separates the banner, loads and individual rules with blank lines.
banner, loads, *rules = path.read_text().strip().split("\n\n")
groups = {kind: [] for kind in sections}
for rule in rules:
    if rule in sections.values():
        continue
    kind = rule.partition("(")[0]
    if kind not in groups or not rule.endswith(")"):
        raise ValueError(f"Unexpected Reindeer output near {rule.splitlines()[0]}")
    groups[kind].append(rule)

result = [banner, loads]
for kind, heading in sections.items():
    if groups[kind]:
        result.extend([heading, *groups[kind]])
path.write_text("\n\n".join(result) + "\n")
