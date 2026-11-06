"""Fail unless every parity-inventory row is assigned to exactly one place in the roadmap.

Run from the repo root: python3 docs/superpowers/plans/roadmap_check.py
"""
import re
import sys
from collections import Counter
from pathlib import Path

INVENTORY = Path('docs/superpowers/specs/2026-11-06-flutter-parity-inventory.md')
ROADMAP = Path('docs/superpowers/plans/2026-11-06-flutter-desktop-roadmap.md')
ID = re.compile(r'\bP(?:\d\d|X|N)-\d\d\b')

inventory_ids = {m for line in INVENTORY.read_text().splitlines()
                 if line.startswith('|') for m in ID.findall(line.split('|')[1])}
section = ROADMAP.read_text().split('## Where every inventory row goes', 1)[1].split('\n## ', 1)[0]
# Only the assignment bullets count; notes below them may mention IDs as examples.
assigned = Counter(i for line in section.splitlines() if line.startswith('- **') for i in ID.findall(line))

missing = sorted(inventory_ids - assigned.keys())
twice = sorted(i for i, n in assigned.items() if n > 1)
unknown = sorted(assigned.keys() - inventory_ids)
print(f'{len(inventory_ids)} inventory rows, {len(assigned)} assigned')
for label, ids in (('missing', missing), ('assigned twice', twice), ('not in inventory', unknown)):
    if ids:
        print(f'{label}: {", ".join(ids)}')
sys.exit(1 if missing or twice or unknown else 0)
