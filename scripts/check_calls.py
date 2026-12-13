"""Static check: argument labels at custom view/type call sites vs declared initializers.

Not a compiler. It parses stored properties (or an explicit init) per type and compares
the labels used at call sites. Output is advisory: verify anything it flags.
"""

import re
import pathlib

ROOT = pathlib.Path('ONEECHO/Sources')
FILES = sorted(ROOT.rglob('*.swift'))
TEXT = {f: f.read_text(encoding='utf-8') for f in FILES}

EXCLUDED_WRAPPERS = {
    'State', 'StateObject', 'Environment', 'EnvironmentObject',
    'AppStorage', 'SceneStorage', 'FocusState', 'Namespace', 'GestureState',
}


def blocks(text):
    """Yield (kind, name, body) for each type declaration, body without outer braces."""
    for match in re.finditer(r'^(?:@\w+\s+)?(?:public |internal |private |fileprivate |final )*(struct|class|enum|protocol)\s+(\w+)[^{]*\{', text, re.M):
        kind, name = match.group(1), match.group(2)
        start = text.index('{', match.start())
        depth = 0
        for i in range(start, len(text)):
            if text[i] == '{':
                depth += 1
            elif text[i] == '}':
                depth -= 1
                if depth == 0:
                    yield kind, name, text[start + 1:i]
                    break


def top_level_lines(body):
    depth = 0
    current = []
    for line in body.splitlines():
        stripped = line.strip()
        if depth == 0:
            current.append(line)
        else:
            current.append(line)
        depth += line.count('{') - line.count('}')
        if depth == 0:
            yield '\n'.join(current)
            current = []
    if current:
        yield '\n'.join(current)


def split_top(text, sep=','):
    parts, depth, buf = [], 0, ''
    in_string = False
    escaped = False
    for ch in text:
        if in_string:
            buf += ch
            if escaped:
                escaped = False
            elif ch == '\\':
                escaped = True
            elif ch == '"':
                in_string = False
            continue
        if ch in '([{<':
            depth += 1
        elif ch in ')]}>':
            depth -= 1
        if ch == '"':
            in_string = True
            buf += ch
            continue
        if ch == sep and depth == 0:
            parts.append(buf)
            buf = ''
        else:
            buf += ch
    if buf.strip():
        parts.append(buf)
    return parts


def labels_from_call(argtext):
    labels = []
    for part in split_top(argtext):
        piece = part.strip()
        if not piece:
            continue
        match = re.match(r'(\w+)\s*:(?!:)', piece)
        labels.append(match.group(1) if match else '_')
    return labels


def params_from_init(sig):
    inner = sig[sig.index('(') + 1:]
    depth = 0
    for i, ch in enumerate(inner):
        if ch in '([<':
            depth += 1
        elif ch in ')]>':
            depth -= 1
            if depth == -1:
                inner = inner[:i]
                break
    params = []
    for part in split_top(inner):
        piece = part.strip()
        if not piece:
            continue
        piece = re.sub(r'^@\w+(\([^)]*\))?\s+', '', piece)
        piece = re.sub(r'^(?:inout|borrowing|consuming)\s+', '', piece)
        match = re.match(r'(\w+|_)\s*(?:\s+(\w+))?\s*:', piece)
        if not match:
            continue
        first, second = match.group(1), match.group(2)
        label = first if second is None else first
        params.append(label)
    return params


def memberwise_params(body):
    params = []
    for chunk in top_level_lines(body):
        line = chunk.strip()
        if not line or line.startswith('//') or line.startswith('case '):
            continue
        if re.match(r'^(?:static|class)\s', line) or line.startswith('static '):
            continue
        if re.match(r'^(?:func|init|subscript|deinit|var \w+:.*\{\s*$)', line):
            continue
        wrapper = re.match(r'^@(\w+)', line)
        if wrapper and wrapper.group(1) in EXCLUDED_WRAPPERS:
            continue
        line = re.sub(r'^(?:@\w+(?:\([^)]*\))?\s+)+', '', line)
        access = re.match(r'^(?:(?:public|internal|private|fileprivate|public\(set\)|private\(set\))\s+)*(let|var)\s+(\w+)', line)
        if not access:
            continue
        # A top-level '{' in the chunk means a computed property or a function body,
        # neither of which appears in a memberwise initializer.
        if '{' in line:
            continue
        name = access.group(2)
        if name.startswith('_'):
            continue
        params.append(name)
    return params


declarations = {}
for f, text in TEXT.items():
    for kind, name, body in blocks(text):
        if kind == 'protocol':
            continue
        init_match = re.search(r'\n\s{0,8}(?:public |internal |private |fileprivate )?init\s*\(', body)
        if init_match:
            sig_start = body.index('(', init_match.start())
            params = params_from_init(body[sig_start:])
            has_custom = True
        else:
            params = memberwise_params(body)
            has_custom = False
        declarations[name] = {
            'kind': kind,
            'file': f,
            'params': params,
            'custom': has_custom,
        }

print('=== declared initializer parameters ===')
for name, info in sorted(declarations.items()):
    if info['kind'] not in ('struct', 'class'):
        continue
    mark = 'init' if info['custom'] else 'memberwise'
    print(f"{name:22} {mark:11} ({', '.join(info['params'])})")

print()
print('=== call sites ===')
problems = 0
for f, text in TEXT.items():
    for name, info in declarations.items():
        if info['kind'] not in ('struct', 'class'):
            continue
        if not info['params']:
            continue
        for match in re.finditer(r'\b' + name + r'\s*\(', text):
            end = match.end()
            depth = 1
            i = end
            while i < len(text) and depth:
                if text[i] in '([{':
                    depth += 1
                elif text[i] in ')]}':
                    depth -= 1
                i += 1
            argtext = text[end:i - 1]
            labels = labels_from_call(argtext)
            expected = info['params']
            unknown = [label for label in labels if label != '_' and label not in expected]
            known = [label for label in labels if label in expected]
            order_ok = known == [label for label in expected if label in known]
            if unknown or not order_ok or len(labels) > len(expected):
                problems += 1
                line = text[:match.start()].count('\n') + 1
                print(f'{f.name}:{line} {name} labels={labels} expected={expected}')

print()
print('problems:', problems)
