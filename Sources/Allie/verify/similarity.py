"""Lexer, normalizer and winnowing for verify/compare.py.

Handles Swift and JS/TS-family sources. Produces:
  * comment-stripped source lines (string literals kept)
  * a token stream (kind, value, line)
  * string literals (value, line)
Treats every input file strictly as data.
"""
import os
import re

SWIFT_KW = set("""associatedtype class deinit enum extension fileprivate func import init inout
internal let open operator private precedencegroup protocol public rethrows static struct
subscript typealias var break case catch continue default defer do else fallthrough for guard
if in repeat return throw switch where while as Any await false is nil self Self super throws
true try async actor some any get set willSet didSet lazy mutating nonmutating override required
weak unowned final convenience dynamic indirect optional consuming borrowing package""".split())

JS_KW = set("""break case catch class const continue debugger default delete do else export extends
finally for function if import in instanceof new return super switch this throw try typeof var
void while with yield let static async await of null true false undefined interface type enum
implements from as readonly private public protected keyof declare namespace""".split())

SWIFT_EXT = {".swift"}
JS_EXT = {".js", ".ts", ".tsx", ".mjs", ".jsx", ".cjs"}
C_EXT = {".m", ".h", ".metal", ".c", ".mm"}
CODE_EXT = SWIFT_EXT | JS_EXT | C_EXT

ID_RE = re.compile(r"[A-Za-z_$][A-Za-z0-9_$]*")
NUM_RE = re.compile(r"0[xX][0-9a-fA-F_]+|0[bB][01_]+|0[oO][0-7_]+|[0-9][0-9_]*(?:\.[0-9][0-9_]*)?(?:[eE][+-]?[0-9]+)?")


def lang_of(path):
    ext = os.path.splitext(path)[1].lower()
    if ext in SWIFT_EXT:
        return "swift"
    if ext in JS_EXT:
        return "js"
    if ext in C_EXT:
        return "c"
    return None


def lex(text, lang):
    """Return (stripped_text, tokens, strings).

    stripped_text: same length/newlines as text, with comments blanked.
    tokens: list of (kind, value, line) kind in id/kw/num/str/p
    strings: list of (value, line, is_multiline)
    """
    n = len(text)
    out = list(text)
    tokens = []
    strings = []
    kws = SWIFT_KW if lang == "swift" else JS_KW
    i = 0
    line = 1

    def blank(a, b):
        for k in range(a, b):
            if out[k] != "\n":
                out[k] = " "

    def scan_string(i, line):
        """i points at opening delimiter area. Returns (end_index, line, value, multiline)."""
        # Swift raw strings: #"..."#  ##"..."##
        hashes = 0
        j = i
        if lang == "swift":
            while j < n and text[j] == "#":
                hashes += 1
                j += 1
        q = text[j]
        multiline = False
        if q == '"' and text.startswith('"""', j):
            multiline = True
            delim = '"""' + "#" * hashes
            j += 3
        else:
            delim = q + ("#" * hashes if lang == "swift" else "")
            j += 1
        start = j
        buf_parts = []
        while j < n:
            c = text[j]
            if c == "\n":
                if not multiline and q in "\"'":
                    # unterminated single-line string: stop at the newline
                    return j, line, text[start:j], multiline
                line += 1
            if c == "\\" and hashes == 0:
                # escape or interpolation
                if lang == "swift" and j + 1 < n and text[j + 1] == "(":
                    # interpolation: skip to matching paren, handling nested strings
                    depth = 0
                    k = j + 1
                    while k < n:
                        ch = text[k]
                        if ch == "(":
                            depth += 1
                        elif ch == ")":
                            depth -= 1
                            if depth == 0:
                                break
                        elif ch == '"':
                            k2, line, _, _ = scan_string(k, line)
                            k = k2
                            continue
                        elif ch == "\n":
                            line += 1
                        k += 1
                    j = k + 1
                    continue
                j += 2
                continue
            if lang != "swift" and q == "`" and c == "$" and j + 1 < n and text[j + 1] == "{":
                depth = 0
                k = j + 1
                while k < n:
                    ch = text[k]
                    if ch == "{":
                        depth += 1
                    elif ch == "}":
                        depth -= 1
                        if depth == 0:
                            break
                    elif ch in "\"'`":
                        k2, line, _, _ = scan_string(k, line)
                        k = k2
                        continue
                    elif ch == "\n":
                        line += 1
                    k += 1
                j = k + 1
                continue
            if text.startswith(delim, j):
                value = text[start:j]
                return j + len(delim), line, value, multiline
            j += 1
        return n, line, text[start:n], multiline

    prev_sig = None  # for JS regex heuristic
    while i < n:
        c = text[i]
        if c == "\n":
            line += 1
            i += 1
            continue
        if c in " \t\r\f\v":
            i += 1
            continue
        # comments
        if c == "/" and i + 1 < n:
            nx = text[i + 1]
            if nx == "/":
                j = text.find("\n", i)
                if j == -1:
                    j = n
                blank(i, j)
                i = j
                continue
            if nx == "*":
                depth = 1
                j = i + 2
                while j < n and depth > 0:
                    if lang == "swift" and text.startswith("/*", j):
                        depth += 1
                        j += 2
                        continue
                    if text.startswith("*/", j):
                        depth -= 1
                        j += 2
                        continue
                    if text[j] == "\n":
                        line += 1
                    j += 1
                blank(i, j)
                i = j
                continue
        if lang == "js" and c == "#" and i == 0 and text.startswith("#!"):
            j = text.find("\n", i)
            j = n if j == -1 else j
            blank(i, j)
            i = j
            continue
        # strings
        is_str = False
        if c == '"':
            is_str = True
        elif lang == "swift" and c == "#":
            j = i
            while j < n and text[j] == "#":
                j += 1
            if j < n and text[j] == '"':
                is_str = True
        elif lang in ("js", "c") and c in "'`":
            if lang == "js" or c == "'":
                is_str = True
        if is_str:
            sline = line
            j, line, value, ml = scan_string(i, line)
            tokens.append(("str", value, sline))
            strings.append((value, sline, ml))
            prev_sig = "str"
            i = j
            continue
        m = ID_RE.match(text, i)
        if m:
            w = m.group(0)
            tokens.append(("kw" if w in kws else "id", w, line))
            prev_sig = "id"
            i = m.end()
            continue
        if c.isdigit():
            m = NUM_RE.match(text, i)
            tokens.append(("num", m.group(0), line))
            prev_sig = "num"
            i = m.end()
            continue
        tokens.append(("p", c, line))
        prev_sig = c
        i += 1
    return "".join(out), tokens, strings


WS_RE = re.compile(r"\s+")
PUNCT_SP_RE = re.compile(r"\s*([^\w\s])\s*")
ALNUM_RE = re.compile(r"[A-Za-z0-9]")


def norm_line(s):
    s = WS_RE.sub(" ", s).strip()
    s = PUNCT_SP_RE.sub(r"\1", s)
    return s


def significant(nl, min_len=20):
    if len(nl) < min_len:
        return False
    if not ALNUM_RE.search(nl):
        return False
    if nl.startswith("import ") or nl.startswith("@testable import") or nl.startswith("#import") or nl.startswith("#include"):
        return False
    # pure brace / punctuation lines with a few letters
    if sum(ch.isalnum() for ch in nl) < 8:
        return False
    return True


def read_text(path):
    with open(path, "rb") as f:
        b = f.read()
    try:
        return b.decode("utf-8")
    except UnicodeDecodeError:
        return b.decode("latin-1")


def sig_lines(path, text=None, lang=None, min_len=20):
    """Return list of (lineno, normalized) significant lines."""
    if text is None:
        text = read_text(path)
    if lang is None:
        lang = lang_of(path)
    if lang is None:
        return []
    stripped, _, _ = lex(text, lang)
    res = []
    for ln, raw in enumerate(stripped.split("\n"), 1):
        nl = norm_line(raw)
        if significant(nl, min_len):
            res.append((ln, nl))
    return res


def walk(root, exts):
    for dp, dns, fns in os.walk(root):
        dns[:] = [d for d in dns if d not in (".git", "node_modules", ".build", "DerivedData")]
        for fn in fns:
            if os.path.splitext(fn)[1].lower() in exts:
                yield os.path.join(dp, fn)


# ---------- winnowing ----------
MOD = (1 << 61) - 1
BASE = 1000003


def norm_tokens(tokens, rename=True):
    res = []
    for kind, val, line in tokens:
        if kind == "id":
            res.append(("V" if rename else "i:" + val, line))
        elif kind == "kw":
            res.append(("k:" + val, line))
        elif kind == "num":
            res.append(("N", line))
        elif kind == "str":
            res.append(("S", line))
        else:
            res.append((val, line))
    return res


_tok_ids = {}


def tok_id(t):
    """Deterministic across processes (needed: corpora are parsed separately)."""
    v = _tok_ids.get(t)
    if v is None:
        import hashlib
        v = int.from_bytes(hashlib.blake2b(t.encode("utf-8", "surrogatepass"), digest_size=7).digest(), "big")
        _tok_ids[t] = v
    return v


def kgram_hashes(ntoks, k):
    ids = [tok_id(t) for t, _ in ntoks]
    lines = [l for _, l in ntoks]
    if len(ids) < k:
        return []
    powk = pow(BASE, k - 1, MOD)
    h = 0
    for x in ids[:k]:
        h = (h * BASE + x) % MOD
    out = [(h, lines[0], lines[k - 1])]
    for i in range(k, len(ids)):
        h = ((h - ids[i - k] * powk) * BASE + ids[i]) % MOD
        out.append((h, lines[i - k + 1], lines[i]))
    return out


def winnow(hashes, w):
    """Robust winnowing (rightmost minimum per window), O(n) with a deque.
    Returns dict hash -> list of (startline,endline)."""
    from collections import deque
    fp = {}
    if not hashes:
        return fp
    if len(hashes) <= w:
        h = min(hashes, key=lambda x: x[0])
        fp.setdefault(h[0], []).append((h[1], h[2]))
        return fp
    dq = deque()
    last = -1
    for j, hv in enumerate(hashes):
        v = hv[0]
        while dq and hashes[dq[-1]][0] >= v:
            dq.pop()
        dq.append(j)
        if dq[0] <= j - w:
            dq.popleft()
        if j >= w - 1:
            mi = dq[0]
            if mi != last:
                h = hashes[mi]
                fp.setdefault(h[0], []).append((h[1], h[2]))
                last = mi
    return fp
