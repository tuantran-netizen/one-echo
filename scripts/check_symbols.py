import re
import pathlib

root = pathlib.Path('ONEECHO/Sources')
files = list(root.rglob('*.swift'))
text = {f: f.read_text(encoding='utf-8') for f in files}


def block(t, header):
    m = re.search(header + r'\s*\{(.*?)\n\}', t, re.S)
    return m.group(1) if m else ''


ns_members = {}
for f, t in text.items():
    body = block(t, r'enum Echo')
    if body:
        ns_members['Echo'] = set(re.findall(r'static (?:let|var) (\w+)', body))
    for name in ('Fmt', 'Device', 'Haptics', 'Prefs', 'SpeechLanguage'):
        body = block(t, r'enum ' + name)
        if body:
            ns_members[name] = set(re.findall(r'static (?:func|let|var) (\w+)', body))

for ns, members in ns_members.items():
    used = set()
    for t in text.values():
        used |= set(re.findall(r'\b' + ns + r'\.(\w+)', t))
    missing = sorted(u for u in used if u not in members)
    print(f'{ns}: defined={sorted(members)}')
    print(f'{ns}: MISSING={missing or "none"}')

print('--- leftovers ---')
for f, t in text.items():
    if 'Color(hex: 0x04120C)' in t and f.name != 'Theme.swift':
        print('ink literal in', f)
    if 'dragging' in t:
        print('dragging in', f)
print('done')
