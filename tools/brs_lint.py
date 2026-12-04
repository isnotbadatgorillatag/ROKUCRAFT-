#!/usr/bin/env python3
"""
Lightweight static checks for RokuCraft's BrightScript (no Roku required):
  * block structure (Sub/Function/If/For/While and their End forms)
  * calls to undefined functions and wrong argument counts
  * duplicate function definitions (BrightScript forbids them)
  * reserved words / builtins used as variable names
  * single-line If with ':'-chained statements (ambiguous)
Usage: python tools/brs_lint.py [roku_dir]
"""
import os, re, sys

ROOT = sys.argv[1] if len(sys.argv) > 1 else os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "roku")

BUILTINS = {
    "createobject", "int", "fix", "abs", "sqr", "sin", "cos", "tan", "atn", "log", "exp", "rnd", "str",
    "stri", "val", "len", "mid", "left", "right", "instr", "lcase", "ucase", "chr", "asc", "formatjson",
    "parsejson", "readasciifile", "writeasciifile", "wait", "type", "getinterface", "box", "tr", "sgn",
    "csng", "cdbl", "uptime", "rungarbagecollector", "getglobalaa", "substitute", "strtoi", "print",
}
RESERVED = {
    "and", "box", "createobject", "dim", "each", "else", "elseif", "end", "endfunction", "endif", "endsub",
    "endwhile", "eval", "exit", "exitwhile", "false", "for", "function", "getglobalaa", "getlastruncompileerror",
    "getlastrunruntimeerror", "goto", "if", "invalid", "let", "line_num", "next", "not", "objfun", "or",
    "pos", "print", "rem", "return", "run", "step", "stop", "sub", "tab", "then", "to", "true", "type",
    "while", "mod",
}
SHADOW = BUILTINS | {"string", "object", "integer", "float", "double", "boolean", "dynamic"}
KEYWORDS = RESERVED | {"as", "in", "then", "mod", "not", "and", "or"}

def strip(line):
    out, ins = [], False
    i = 0
    while i < len(line):
        ch = line[i]
        if ch == '"':
            if ins and i + 1 < len(line) and line[i + 1] == '"':
                out.append("__"); i += 2; continue
            ins = not ins
            out.append('"')
        elif ch == "'" and not ins:
            break
        else:
            out.append("_" if ins else ch)
        i += 1
    s = "".join(out).rstrip()
    if re.match(r"^\s*rem\b", s, re.I):
        return ""
    return s

def split_args(s):
    depth, cur, args = 0, "", []
    for ch in s:
        if ch in "([{":
            depth += 1
        elif ch in ")]}":
            depth -= 1
        if ch == "," and depth == 0:
            args.append(cur); cur = ""
        else:
            cur += ch
    if cur.strip():
        args.append(cur)
    return args

def main():
    files = []
    for d in ("source", "components"):
        p = os.path.join(ROOT, d)
        for fn in sorted(os.listdir(p)):
            if fn.endswith(".brs"):
                files.append(os.path.join(p, fn))
    defs, calls, errors = {}, [], []
    comp_funcs = {}
    for path in files:
        is_comp = os.sep + "components" + os.sep in path
        rel = os.path.relpath(path, ROOT)
        stack = []
        with open(path, encoding="utf-8") as f:
            lines = f.read().split("\n")
        for no, raw in enumerate(lines, 1):
            s = strip(raw)
            t = s.strip()
            if not t:
                continue
            low = t.lower()
            m = re.match(r"^(sub|function)\s+([a-z_][a-z0-9_]*)\s*\((.*)\)", low)
            if m:
                if stack:
                    errors.append(f"{rel}:{no}: {m.group(1)} inside unclosed {stack[-1][0]} (line {stack[-1][1]})")
                    stack = []
                name = m.group(2)
                params = [a for a in split_args(m.group(3))]
                nreq = sum(1 for a in params if "=" not in a)
                key = (name if not is_comp else rel + ":" + name)
                if key in defs:
                    errors.append(f"{rel}:{no}: duplicate definition of {name} (also {defs[key][0]})")
                defs[key] = (f"{rel}:{no}", nreq, len(params))
                for a in params:
                    pn = a.strip().split()[0] if a.strip() else ""
                    if pn in RESERVED or pn in SHADOW:
                        errors.append(f"{rel}:{no}: parameter name '{pn}' is reserved/builtin")
                stack.append((m.group(1), no))
                continue
            if re.match(r"^end\s*(sub|function)\b", low):
                kind = re.match(r"^end\s*(sub|function)", low).group(1)
                if not stack or stack[-1][0] != kind:
                    errors.append(f"{rel}:{no}: 'end {kind}' does not match {stack[-1] if stack else 'nothing'}")
                stack = [x for x in stack if x[0] not in ("sub", "function")]
                continue
            # statements may be ':'-separated (outside strings)
            parts = [p.strip() for p in t.split(":")] if not re.match(r"^if\b", low) else [t]
            if re.match(r"^if\b", low) and not re.search(r"\bthen\s*$", low):
                # single-line if
                after = re.split(r"\bthen\b", t, flags=re.I, maxsplit=1)
                tail = after[1] if len(after) == 2 else ""
                while re.search(r"\{[^{}]*\}", tail):
                    tail = re.sub(r"\{[^{}]*\}", "AA", tail)
                if ":" in tail and not re.search(r"\bfor\b", tail, re.I):
                    errors.append(f"{rel}:{no}: single-line If with ':' chain (put statements in a block)")
            for st in parts:
                sl = st.lower()
                if re.match(r"^if\b", sl):
                    if re.search(r"\bthen\s*$", sl):
                        stack.append(("if", no))
                elif re.match(r"^else\s*if\b", sl) or re.match(r"^elseif\b", sl) or re.match(r"^else\s*$", sl):
                    if not stack or stack[-1][0] != "if":
                        errors.append(f"{rel}:{no}: else without if")
                elif re.match(r"^end\s*if\b", sl):
                    if not stack or stack[-1][0] != "if":
                        errors.append(f"{rel}:{no}: end if mismatch, open={stack[-1] if stack else None}")
                    else:
                        stack.pop()
                elif re.match(r"^for\b", sl):
                    stack.append(("for", no))
                elif re.match(r"^(end\s*for|next)\b", sl):
                    if not stack or stack[-1][0] != "for":
                        errors.append(f"{rel}:{no}: end for mismatch, open={stack[-1] if stack else None}")
                    else:
                        stack.pop()
                elif re.match(r"^while\b", sl):
                    stack.append(("while", no))
                elif re.match(r"^end\s*while\b", sl):
                    if not stack or stack[-1][0] != "while":
                        errors.append(f"{rel}:{no}: end while mismatch, open={stack[-1] if stack else None}")
                    else:
                        stack.pop()
                # assignment to reserved names
                am = re.match(r"^([a-z_][a-z0-9_]*)\s*=(?!=)", sl)
                if am and am.group(1) in (RESERVED | SHADOW) and am.group(1) not in ("print",):
                    errors.append(f"{rel}:{no}: assignment to reserved/builtin name '{am.group(1)}'")
                fm = re.match(r"^for\s+(each\s+)?([a-z_][a-z0-9_]*)", sl)
                if fm and fm.group(2) in (RESERVED | SHADOW):
                    errors.append(f"{rel}:{no}: loop variable '{fm.group(2)}' is reserved/builtin")
            # calls
            for cm in re.finditer(r"(?<![\.\w])([A-Za-z_][A-Za-z0-9_]*)\s*\(", s):
                name = cm.group(1).lower()
                if name in KEYWORDS or name in BUILTINS:
                    continue
                # argument count
                depth, j, buf = 1, cm.end(), ""
                while j < len(s) and depth > 0:
                    if s[j] == "(":
                        depth += 1
                    elif s[j] == ")":
                        depth -= 1
                        if depth == 0:
                            break
                    buf += s[j]
                    j += 1
                nargs = len(split_args(buf)) if buf.strip() else 0
                calls.append((rel, no, name, nargs, is_comp))
        if stack:
            errors.append(f"{rel}: unclosed blocks at EOF: {stack}")
    # resolve calls (array indexing like a(1) does not exist in BrightScript)
    known_locals = set()
    for rel, no, name, nargs, is_comp in calls:
        key = name if not is_comp else rel + ":" + name
        d = defs.get(key) or defs.get(name)
        if d is None:
            if name in ("init", "onkeyevent"):
                continue
            errors.append(f"{rel}:{no}: call to undefined function {name}()")
            continue
        _, nreq, nmax = d
        if nargs < nreq or nargs > nmax:
            errors.append(f"{rel}:{no}: {name}() called with {nargs} args, expects {nreq}..{nmax}")
    for e in errors:
        print(e)
    print(f"{len(files)} files, {len(defs)} functions, {len(calls)} calls, {len(errors)} problems")
    return 1 if errors else 0

if __name__ == "__main__":
    sys.exit(main())
