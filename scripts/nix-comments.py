#!/usr/bin/env python3
"""Find, measure and rewrite Nix comments without touching strings.

  nix-comments.py stats [PATH...]          per-file lines, comment lines, longest block
  nix-comments.py list FILE                comment blocks with ids and the code line after each
  nix-comments.py apply FILE MAP.json      {"<id>": "new text" | ""}; ids not named are kept
  nix-comments.py strings FILE [MIN]       description / mkEnableOption strings of MIN+ lines
  nix-comments.py apply-strings FILE MAP.json [MIN]

A `#` inside a string is code, not a comment: editing it changes the derivation.
"""

import json
import pathlib
import re
import sys


def comment_spans(src):
    """Yield (start, end) offsets of `#` comments that are Nix code, not string content."""
    stack = ["code"]  # code | dq | ind ; "code" entries above the first are interpolations
    depth = [0]
    i, n = 0, len(src)
    while i < n:
        st, c, two = stack[-1], src[i], src[i : i + 2]
        if st == "code":
            if c == "#":
                j = src.find("\n", i)
                j = n if j < 0 else j
                yield i, j
                i = j
            elif two == "/*":
                j = src.find("*/", i + 2)
                i = n if j < 0 else j + 2
            elif c == '"':
                stack.append("dq"); depth.append(0); i += 1
            elif two == "''":
                stack.append("ind"); depth.append(0); i += 2
            elif c == "{":
                depth[-1] += 1; i += 1
            elif c == "}":
                if depth[-1] == 0 and len(stack) > 1:
                    stack.pop(); depth.pop()
                else:
                    depth[-1] -= 1
                i += 1
            else:
                i += 1
        elif st == "dq":
            if c == "\\":
                i += 2
            elif two == "${":
                stack.append("code"); depth.append(0); i += 2
            elif c == '"':
                stack.pop(); depth.pop(); i += 1
            else:
                i += 1
        else:  # indented string
            three = src[i : i + 3]
            if three in ("'''", "''$", "''\\"):
                i += 4 if three == "''\\" else 3
            elif two == "''":
                stack.pop(); depth.pop(); i += 2
            elif two == "${":
                stack.append("code"); depth.append(0); i += 2
            else:
                i += 1


def blocks(src):
    """Group full-line comments into blocks: [(first_line, last_line, [text...])], 0-based."""
    starts = [0]
    for k, ch in enumerate(src):
        if ch == "\n":
            starts.append(k + 1)
    lines = src.split("\n")
    full = {}
    import bisect
    for a, _ in comment_spans(src):
        ln = bisect.bisect_right(starts, a) - 1
        if src[starts[ln] : a].strip() == "":
            full[ln] = lines[ln].strip()
    out, cur = [], None
    for ln in sorted(full):
        if cur and ln == cur[1] + 1:
            cur[1] = ln; cur[2].append(full[ln])
        else:
            cur = [ln, ln, [full[ln]]]; out.append(cur)
    return lines, out


def nix_files(paths):
    for p in map(pathlib.Path, paths or ["."]):
        if p.is_file():
            yield p
        else:
            yield from sorted(f for f in p.rglob("*.nix") if ".direnv" not in f.parts and ".git" not in f.parts)


def cmd_stats(paths):
    tot = [0, 0]
    for f in nix_files(paths):
        lines, bl = blocks(f.read_text())
        c = sum(b[1] - b[0] + 1 for b in bl)
        longest = max((b[1] - b[0] + 1 for b in bl), default=0)
        tot[0] += len(lines); tot[1] += c
        print(f"{len(lines):6d} {c:6d} {longest:4d}  {f}")
    print(f"{tot[0]:6d} {tot[1]:6d}       total ({100 * tot[1] // max(tot[0], 1)}% comments)")


def cmd_list(path):
    lines, bl = blocks(pathlib.Path(path).read_text())
    for k, (a, b, text) in enumerate(bl):
        after = next((l.strip() for l in lines[b + 1 : b + 4] if l.strip()), "")
        print(f"@@ {k} · lines {a + 1}-{b + 1} · before: {after[:90]}")
        print("\n".join(text))


def cmd_apply(path, mapping):
    p = pathlib.Path(path)
    lines, bl = blocks(p.read_text())
    new = json.loads(pathlib.Path(mapping).read_text())
    for k in sorted((int(x) for x in new), reverse=True):
        a, b, _ = bl[k]
        indent = lines[a][: len(lines[a]) - len(lines[a].lstrip())]
        repl = [f"{indent}# {t}".rstrip() for t in new[str(k)].split("\n")] if new[str(k)] else []
        lines[a : b + 1] = repl
    out, blank = [], False
    for l in lines:  # collapse the double blank lines a deleted block leaves behind
        if l.strip() == "" and blank:
            continue
        blank = l.strip() == ""
        out.append(l)
    p.write_text("\n".join(out))


DESC = re.compile(r"(description\s*=|mkEnableOption)\s*''")
ESCAPES = ("'''", "''$", "''\\")


def desc_strings(src, min_lines):
    """[(start, end, body)] of indented strings after `description =` or `mkEnableOption`."""
    out = []
    for m in DESC.finditer(src):
        i = a = m.end()
        while i < len(src) and (src[i : i + 3] in ESCAPES or src[i : i + 2] != "''"):
            i += 3 if src[i : i + 3] in ESCAPES else 1
        body = src[a:i]
        if body.count("\n") >= min_lines and "${" not in body:
            out.append((a, i, body))
    return out


def cmd_strings(path, min_lines):
    for k, (_, _, body) in enumerate(desc_strings(pathlib.Path(path).read_text(), min_lines)):
        print(f"@@ {k} · {body.count(chr(10))} lines")
        print("\n".join(l.strip() for l in body.strip("\n").split("\n")))


def cmd_apply_strings(path, mapping, min_lines):
    p = pathlib.Path(path)
    src = p.read_text()
    new = json.loads(pathlib.Path(mapping).read_text())
    found = desc_strings(src, min_lines)
    for k in sorted((int(x) for x in new), reverse=True):
        a, b, body = found[k]
        close = body.split("\n")[-1]  # indentation of the closing quotes
        lines = [f"{close}  {t}".rstrip() for t in new[str(k)].split("\n")]
        src = src[:a] + "\n" + "\n".join(lines) + "\n" + close + src[b:]
    p.write_text(src)


if __name__ == "__main__":
    a = sys.argv[1:]
    if a[:1] == ["stats"]:
        cmd_stats(a[1:])
    elif a[:1] == ["list"] and len(a) == 2:
        cmd_list(a[1])
    elif a[:1] == ["apply"] and len(a) == 3:
        cmd_apply(a[1], a[2])
    elif a[:1] == ["strings"] and len(a) in (2, 3):
        cmd_strings(a[1], int(a[2]) if len(a) == 3 else 4)
    elif a[:1] == ["apply-strings"] and len(a) in (3, 4):
        cmd_apply_strings(a[1], a[2], int(a[3]) if len(a) == 4 else 4)
    else:
        sys.exit(__doc__)
