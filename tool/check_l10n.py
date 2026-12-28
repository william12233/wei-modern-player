#!/usr/bin/env python3
"""Fail if a hard-coded Chinese display string bypasses tr()/trf().

Scans lib/*.dart string literals (comments excluded, nested
interpolation literals included). A Chinese literal is allowed
only when it is the source argument of tr()/trf(), or on the
explicit allowlist below (matching needles / enum source labels
that are translated at display time). Also verifies every
tr()/trf() source exists in lib/l10n/app_zh.arb and has an
English entry in app_en.arb.
"""
import glob
import json
import pathlib
import re
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
CJK = re.compile(r'[㐀-鿿]')

# file -> templates that are not display text (error-matching
# needles, enum label sources translated via a getter).
ALLOW = {
    'lib/playback_error.dart': {
        '未授權', '權限', '網路', '連線', '找不到', '不存在', '格式', '不支援', '解碼',
    },
    'lib/settings_store.dart': {
        '倍速', '字幕', 'PiP 子母畫面', '右上角解碼器顯示', '解析度 / 幀率顯示',
        '時間顯示', '掉幀 / 速度資訊', '音量控制', '鎖定', '截圖', '音軌',
        'A-B 循環', '播放佇列', '逐幀', '詳細資訊',
    },
}
SKIP_FILES = {'lib/l10n_strings.dart'}


def scan(s):
    """Yield (start, end, literal) for every string literal,
    including literals nested inside ${...} interpolation."""
    i = 0
    while i < len(s):
        if s.startswith('//', i):
            j = s.find('\n', i)
            i = len(s) if j < 0 else j
            continue
        if s.startswith('/*', i):
            j = s.find('*/', i)
            i = len(s) if j < 0 else j + 2
            continue
        m = re.match(r"(r?)('''|\"\"\"|'|\")", s[i:])
        if m and (i == 0 or not (s[i - 1].isalnum() or s[i - 1] == '_')):
            raw, quote = m.groups()
            start = i
            i += len(raw) + len(quote)
            depth = 0
            nested = []
            while i < len(s):
                if depth == 0 and s.startswith(quote, i):
                    i += len(quote)
                    break
                c = s[i]
                if not raw and c == '\\':
                    i += 2
                    continue
                if not raw and s.startswith('${', i):
                    depth += 1
                    i += 2
                    continue
                if depth > 0:
                    m2 = re.match(r"(r?)('''|\"\"\"|'|\")", s[i:])
                    if m2:
                        # Recurse into the interpolation expression.
                        # Scan just this nested literal.
                        r2, q2 = m2.groups()
                        j = i + len(r2) + len(q2)
                        while j < len(s):
                            if not r2 and s[j] == '\\':
                                j += 2
                                continue
                            if s.startswith(q2, j):
                                j += len(q2)
                                break
                            j += 1
                        nested.append((i, j, s[i:j]))
                        i = j
                        continue
                    if c == '{':
                        depth += 1
                    elif c == '}':
                        depth -= 1
                i += 1
            yield start, i, s[start:i]
            yield from nested
            continue
        i += 1


def template(lit):
    m = re.match(r"(r?)('''|\"\"\"|'|\")", lit)
    raw, quote = m.groups()
    body = lit[len(raw) + len(quote):-len(quote)]
    parts, args, cur, i = [], 0, '', 0
    while i < len(body):
        if not raw and body.startswith('${', i):
            depth, j = 1, i + 2
            while j < len(body) and depth:
                if body[j] in '\'"':
                    q = body[j]
                    j += 1
                    while j < len(body):
                        if body[j] == '\\':
                            j += 2
                            continue
                        if body[j] == q:
                            j += 1
                            break
                        j += 1
                    continue
                if body[j] == '{':
                    depth += 1
                elif body[j] == '}':
                    depth -= 1
                j += 1
            parts.append(cur)
            cur = ''
            args += 1
            i = j
            continue
        if not raw and body[i] == '$' and i + 1 < len(body) and (
                body[i + 1].isalpha() or body[i + 1] == '_'):
            j = i + 1
            while j < len(body) and (body[j].isalnum() or body[j] == '_'):
                j += 1
            parts.append(cur)
            cur = ''
            args += 1
            i = j
            continue
        cur += body[i]
        i += 1
    parts.append(cur)

    def un(t):
        return (t.replace('\\n', '\n').replace('\\t', '\t')
                 .replace("\\'", "'").replace('\\"', '"')
                 .replace('\\\\', '\\').replace('\\$', '$'))

    out = ''
    for k, p in enumerate(parts):
        out += un(p)
        if k < args:
            out += '{%d}' % k
    return out


def main():
    zh = json.loads((ROOT / 'lib/l10n/app_zh.arb').read_text(encoding='utf8'))
    en = json.loads((ROOT / 'lib/l10n/app_en.arb').read_text(encoding='utf8'))
    zh_values = set(zh.values())
    problems = []
    if set(zh) != set(en):
        problems.append('ARB key mismatch zh/en')
    for f in sorted(glob.glob(str(ROOT / 'lib/*.dart'))):
        rel = str(pathlib.Path(f).relative_to(ROOT))
        if rel in SKIP_FILES:
            continue
        s = pathlib.Path(f).read_text(encoding='utf8')
        for a, b, lit in scan(s):
            t = template(lit)
            if not CJK.search(t):
                continue
            before = s[max(0, a - 48):a]
            is_tr = re.search(r'\btrf?\(\s*$', before) is not None
            line = s.count('\n', 0, a) + 1
            if is_tr:
                if t not in zh_values:
                    problems.append(f'{rel}:{line} tr source missing from ARB: {t!r}')
            elif t not in ALLOW.get(rel, set()):
                problems.append(f'{rel}:{line} hard-coded display string: {t!r}')
    if problems:
        print('\n'.join(problems))
        print(f'{len(problems)} l10n problem(s)')
        return 1
    print('l10n check OK')
    return 0


if __name__ == '__main__':
    sys.exit(main())
