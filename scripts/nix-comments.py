#!/usr/bin/env python3
"""Find, measure and rewrite Nix comments without touching strings.

  nix-comments.py stats [PATH...]          per-file lines, comment lines, longest block
  nix-comments.py list FILE                comment blocks with ids and the code line after each
  nix-comments.py apply FILE MAP.json      {"<id>": "new text" | ""}; ids not named are kept

A `#` inside a string is code, not a comment: editing it changes the derivation.
"""

import json
import pathlib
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


if __name__ == "__main__":
    a = sys.argv[1:]
    if a[:1] == ["stats"]:
        cmd_stats(a[1:])
    elif a[:1] == ["list"] and len(a) == 2:
        cmd_list(a[1])
    elif a[:1] == ["apply"] and len(a) == 3:
        cmd_apply(a[1], a[2])
    else:
        sys.exit(__doc__)
