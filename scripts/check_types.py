import re
import pathlib
from collections import defaultdict

root = pathlib.Path('ONEECHO/Sources')
files = sorted(root.rglob('*.swift'))
text = {f: f.read_text(encoding='utf-8') for f in files}

declared = {}
for f, t in text.items():
    for kind, name in re.findall(r'^(?:@MainActor\s+)?(?:final\s+)?(struct|class|enum|protocol)\s+(\w+)', t, re.M):
        declared[name] = (kind, f)

usages = defaultdict(int)
for f, t in text.items():
    for name in declared:
        hits = len(re.findall(r'\b' + name + r'\b', t))
        if declared[name][1] == f:
            hits -= 1  # the declaration itself
        usages[name] += hits

print(f'{len(declared)} types declared')
unused = sorted((name, kind, str(path)) for name, (kind, path) in declared.items() if usages[name] <= 0)
print('--- never referenced outside declaration ---')
for name, kind, path in unused:
    print(f'  {kind:8} {name:22} {path}')
if not unused:
    print('  none')

print('--- declared (kind, file) ---')
for name, (kind, path) in sorted(declared.items()):
    print(f'  {kind:8} {name:26} {path.name}  uses={usages[name]}')
