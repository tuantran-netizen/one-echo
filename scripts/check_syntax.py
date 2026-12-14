"""Lexical sanity check for Swift sources.

Catches what a compiler would reject first: unbalanced brackets, unterminated
strings, unterminated block comments. Not a parser -- it does not check types or
grammar -- but it finds structural damage in files that were written by hand and
never compiled.
"""
import pathlib
import sys

OPEN = {'(': ')', '[': ']', '{': '}'}
CLOSE = {v: k for k, v in OPEN.items()}


class Frame:
    __slots__ = ('kind', 'hashes', 'open_line', 'line', 'depth')

    def __init__(self, kind, hashes=0, line=0):
        self.kind = kind          # 'code' | 'str' | 'interp'
        self.hashes = hashes      # raw string hash count
        self.line = line
        self.depth = 0            # paren depth inside interpolation


# A closing brace may legitimately run straight into these: they continue the
# statement the brace ended rather than starting a new one.
CONTINUATIONS = {'else', 'catch', 'while', 'where', 'in', 'rethrows'}


def glued_after_brace(text, index):
    """The word glued to a closing brace, when gluing it is a statement error.

    Swift wants a separator between statements on one line, so `}enum X {` is
    rejected where `} else {` and `} catch {` are fine. This is the damage a
    text edit does when it eats a newline, and a bracket counter cannot see it
    because both halves are well-formed tokens.
    """
    j = index + 1
    n = len(text)
    if j >= n:
        return None
    if text[j] == '#':          # #if / #endif / #sourceLocation on one line
        return None
    if not (text[j].isalpha() or text[j] in '_@'):
        return None
    if text[j] == '@':          # an attribute never continues a statement
        return text[j:j + 24].split(None, 1)[0]
    k = j
    while k < n and (text[k].isalnum() or text[k] == '_'):
        k += 1
    word = text[j:k]
    return None if word in CONTINUATIONS else word


def scan(path: pathlib.Path):
    text = path.read_text(encoding='utf-8')
    problems = []
    stack = [Frame('code', line=1)]
    brackets = []
    i = 0
    n = len(text)
    line = 1

    while i < n:
        ch = text[i]
        if ch == '\n':
            line += 1

        top = stack[-1]

        # ---- block comment (nestable in Swift) ----
        if top.kind in ('code', 'interp') and text.startswith('/*', i):
            depth = 1
            start_line = line
            i += 2
            while i < n and depth:
                if text.startswith('/*', i):
                    depth += 1
                    i += 2
                elif text.startswith('*/', i):
                    depth -= 1
                    i += 2
                else:
                    if text[i] == '\n':
                        line += 1
                    i += 1
            if depth:
                problems.append(f'{start_line}: unterminated block comment')
            continue

        # ---- line comment ----
        if top.kind in ('code', 'interp') and text.startswith('//', i):
            while i < n and text[i] != '\n':
                i += 1
            continue

        # ---- open string ----
        if top.kind in ('code', 'interp') and ch == '"':
            hashes = 0
            j = i - 1
            while j >= 0 and text[j] == '#':
                hashes += 1
                j -= 1
            triple = text.startswith('"""', i)
            stack.append(Frame('str', hashes=hashes, line=line))
            stack[-1].depth = 3 if triple else 1
            i += 3 if triple else 1
            continue

        # ---- close string ----
        if top.kind == 'str':
            raw = '#' * top.hashes
            triple = top.depth == 3
            terminator = ('"""' if triple else '"') + raw

            if ch == '\\' and text.startswith('\\' + raw, i):
                j = i + 1 + top.hashes
                if j < n and text[j] == '(':
                    stack.append(Frame('interp', line=line))
                    i = j + 1
                else:
                    i = j + 1
                continue

            if text.startswith(terminator, i):
                stack.pop()
                i += len(terminator)
                continue

            if ch == '\n' and not triple:
                problems.append(f'{top.line}: single-line string spans a line break')
                stack.pop()
                continue

            i += 1
            continue

        # ---- interpolation close ----
        if top.kind == 'interp':
            if ch == '(':
                top.depth += 1
                i += 1
                continue
            if ch == ')':
                if top.depth == 0:
                    stack.pop()
                    i += 1
                    continue
                top.depth -= 1
                i += 1
                continue

        # ---- plain code ----
        if ch in OPEN:
            brackets.append((ch, line))
        elif ch in CLOSE:
            if not brackets:
                problems.append(f'{line}: stray {ch!r} with nothing open')
            else:
                want, opened = brackets.pop()
                if want != CLOSE[ch]:
                    problems.append(
                        f'{line}: {ch!r} closes {want!r} opened on line {opened}'
                    )
            if ch == '}':
                glued = glued_after_brace(text, i)
                if glued:
                    problems.append(
                        f'{line}: {glued!r} follows a closing brace on the same '
                        'line; the new statement needs a line break or a ;'
                    )
        i += 1

    if any(f.kind == 'str' for f in stack):
        bad = [f for f in stack if f.kind == 'str'][-1]
        problems.append(f'{bad.line}: unterminated string')
    if any(f.kind == 'interp' for f in stack):
        bad = [f for f in stack if f.kind == 'interp'][-1]
        problems.append(f'{bad.line}: unterminated string interpolation')
    for ch, opened in brackets:
        problems.append(f'{opened}: {ch!r} never closed')

    return problems


def main() -> int:
    root = pathlib.Path('ONEECHO/Sources')
    files = sorted(root.rglob('*.swift'))
    if not files:
        print('no swift files found', file=sys.stderr)
        return 1

    total = 0
    for path in files:
        found = scan(path)
        total += len(found)
        status = 'ok' if not found else f'{len(found)} problem(s)'
        print(f'{status:>14}  {path.relative_to(root)}')
        for line in found:
            print(f'                {line}')

    print(f'\n{len(files)} files, {total} problems')
    return 0 if total == 0 else 1


if __name__ == '__main__':
    raise SystemExit(main())
