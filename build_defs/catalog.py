"""Discover contracts and registrations from Buck's unconfigured targets."""
import json
from pathlib import Path
import subprocess
from tempfile import NamedTemporaryFile

output = Path(".build/intents.conf")
lines = ["[intent_catalog]"]
registrations = ["[registration_catalog]"]
for package in ("features", "tests/pair"):
    targets = json.loads(subprocess.check_output([
        ".build/buck2", "uquery", f"kind('^(_intent_rule|_registration)$', //{package}/...)",
        "--output-attribute", r"^(buck\.type|variants)$",
    ], text=True))
    key = package.replace("/", "_")
    intents = sorted(label for label, node in targets.items() if node["buck.type"] == "_intent_rule")
    bindings = {label: node["variants"] for label, node in targets.items() if node["buck.type"] == "_registration"}
    lines.append(f"  {key} = {' '.join(intents)}")
    registrations.append(f"  {key} = {json.dumps(bindings, sort_keys=True)}")
lines.extend(registrations)
contents = "\n".join(lines) + "\n"
if not output.exists() or output.read_text() != contents:
    with NamedTemporaryFile(mode="w", dir=output.parent, delete=False) as temp:
        temp.write(contents)
    Path(temp.name).replace(output)
