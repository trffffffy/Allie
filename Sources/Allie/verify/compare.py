#!/usr/bin/env python3
"""Compare this source tree against another codebase and report shared code.

Two standard methods, the same ones plagiarism checkers use:

  1. Line runs: stretches of 3 or more consecutive lines that also appear
     consecutively in one file of the other codebase, after comments are
     stripped and spacing is normalised. Short or punctuation-only lines are
     ignored, so a run is real code.
  2. Fingerprints (winnowing, as in MOSS): every file becomes a set of hashed
     25-token windows. "renamed" replaces every identifier with the same
     placeholder first, so a copy with new variable names still matches;
     "literal" keeps the names. Containment is the share of a file's
     fingerprints that occur in the other codebase. Fingerprints found in
     more than 5 different files on the other side are boilerplate and are
     ignored, as MOSS does; the overall share across every file is the
     headline, and files with fewer than 40 fingerprints are too small to
     score on their own.

Nothing is executed; every file is read as text. The report prints file
names, line numbers and scores, not source text (pass --show for the text
of each run).

Usage:
  python3 -I verify/compare.py --ours Sources --theirs ../other-repo [--history]
                               [--baseline ../unrelated-swift-app] [--json out.json]

--history reads every version of every source file in --theirs's git
history (all branches), so code the other project has since changed still
counts. --baseline runs the same measurement for an independent codebase
against --theirs, which shows what coincidence looks like.
"""
import argparse
import json
import os
import subprocess
import sys
from collections import defaultdict

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import similarity as sim  # noqa: E402

K = 25          # tokens per fingerprint window
W = 8           # winnowing window
MIN_RUN = 3     # lines
COMMON = 400    # a line seen this often on the other side is idiom, not evidence
MIN_FP = 40     # files with fewer fingerprints are too small to score on their own
DF_MAX = 5      # a fingerprint found in more files than this on the other side is boilerplate


class Corpus:
    def __init__(self, name):
        self.name = name
        self.files = []          # (label, sig_lines, fp_renamed, fp_literal)

    def add(self, label, text, lang):
        stripped, tokens, _ = sim.lex(text, lang)
        lines = []
        for ln, raw in enumerate(stripped.split("\n"), 1):
            nl = sim.norm_line(raw)
            if sim.significant(nl):
                lines.append((ln, nl))
        renamed = set(sim.winnow(sim.kgram_hashes(sim.norm_tokens(tokens, True), K), W))
        literal = set(sim.winnow(sim.kgram_hashes(sim.norm_tokens(tokens, False), K), W))
        self.files.append((label, lines, renamed, literal))

    def line_count(self):
        return sum(len(f[1]) for f in self.files)


def load_tree(root, name):
    corpus = Corpus(name)
    for path in sorted(sim.walk(root, sim.CODE_EXT)):
        lang = sim.lang_of(path)
        if lang:
            corpus.add(os.path.relpath(path, root), sim.read_text(path), lang)
    return corpus


def load_history(root, name):
    """Every distinct blob of a source file reachable from any ref."""
    corpus = Corpus(name)
    listing = subprocess.run(["git", "-C", root, "rev-list", "--all", "--objects"],
                             capture_output=True, text=True, check=True).stdout
    wanted = {}
    for row in listing.splitlines():
        sha, _, path = row.partition(" ")
        if path and sim.lang_of(path) and sha not in wanted:
            wanted[sha] = path
    if not wanted:
        return corpus
    # One object per request: writing every id first fills the output pipe
    # while git waits on it, and both sides stall.
    batch = subprocess.Popen(["git", "-C", root, "cat-file", "--batch"],
                             stdin=subprocess.PIPE, stdout=subprocess.PIPE)
    for sha, path in wanted.items():
        batch.stdin.write(f"{sha}\n".encode())
        batch.stdin.flush()
        header = batch.stdout.readline().decode().split()
        if len(header) < 3:
            continue  # "<sha> missing"
        data = batch.stdout.read(int(header[2]))
        batch.stdout.read(1)
        if header[1] != "blob":
            continue  # a directory whose name looks like a source file
        text = data.decode("utf-8", errors="replace")
        corpus.add(f"{path}@{sha[:10]}", text, sim.lang_of(path))
    batch.stdin.close()
    batch.wait()
    return corpus


def build_index(theirs):
    """Lines for run matching, and the other side's fingerprints minus the
    common ones: a fingerprint found in more than DF_MAX different files
    (counted by path, so many versions of one file count once) is shared
    boilerplate, the way MOSS ignores code every submission contains."""
    by_line = defaultdict(list)
    paths = {"renamed": defaultdict(set), "literal": defaultdict(set)}
    for fid, (label, lines, r, l) in enumerate(theirs.files):
        for idx, (_, nl) in enumerate(lines):
            by_line[nl].append((fid, idx))
        path = label.split("@")[0]
        for h in r:
            paths["renamed"][h].add(path)
        for h in l:
            paths["literal"][h].add(path)
    renamed = {h for h, p in paths["renamed"].items() if len(p) <= DF_MAX}
    literal = {h for h, p in paths["literal"].items() if len(p) <= DF_MAX}
    return by_line, renamed, literal


def measure(ours, theirs, index, min_run=MIN_RUN):
    by_line, their_renamed, their_literal = index
    runs = []
    single = 0
    per_file = []
    totals = {"fp": 0, "renamed": 0, "literal": 0}
    for label, lines, renamed, literal in ours.files:
        live = {}
        for i, (ln, nl) in enumerate(lines):
            hits = by_line.get(nl, ())
            if hits:
                single += 1
            nxt = {}
            if 0 < len(hits) <= COMMON:
                for fid, idx in hits:
                    start = live.get((fid, idx - 1))
                    nxt[(fid, idx)] = start if start is not None else i
            for (fid, idx), start in live.items():
                if (fid, idx + 1) not in nxt:
                    length = i - start
                    if length >= min_run:
                        runs.append(_run(label, lines, start, i - 1, theirs, fid, idx))
            live = nxt
        for (fid, idx), start in live.items():
            if len(lines) - start >= min_run:
                runs.append(_run(label, lines, start, len(lines) - 1, theirs, fid, idx))
        shared_r, shared_l = len(renamed & their_renamed), len(literal & their_literal)
        totals["fp"] += len(renamed)
        totals["renamed"] += shared_r
        totals["literal"] += shared_l
        cr = shared_r / len(renamed) if renamed else 0.0
        cl = shared_l / len(literal) if literal else 0.0
        per_file.append({"file": label, "renamed": round(cr, 3), "literal": round(cl, 3),
                         "fingerprints": len(renamed)})
    runs = _dedupe(runs)
    total = ours.line_count()
    per_file = [f for f in per_file if f["fingerprints"] >= MIN_FP]
    per_file.sort(key=lambda f: (f["renamed"], f["literal"]), reverse=True)
    return {
        "files": len(ours.files),
        "significant_lines": total,
        "shared_lines": single,
        "shared_lines_per_1000": round(1000 * single / total, 1) if total else 0,
        "runs": len(runs),
        "longest_run": max((r["length"] for r in runs), default=0),
        "overall_renamed": round(totals["renamed"] / totals["fp"], 4) if totals["fp"] else 0,
        "overall_literal": round(totals["literal"] / totals["fp"], 4) if totals["fp"] else 0,
        "max_renamed": per_file[0]["renamed"] if per_file else 0,
        "max_literal": max((f["literal"] for f in per_file), default=0),
        "top_files": per_file[:25],
        "run_list": sorted(runs, key=lambda r: -r["length"]),
    }


def _run(label, lines, a, b, theirs, fid, idx_end):
    their_label, their_lines = theirs.files[fid][0], theirs.files[fid][1]
    length = b - a + 1
    return {"ours": f"{label}:{lines[a][0]}-{lines[b][0]}",
            "theirs": f"{their_label}:{their_lines[idx_end - length + 1][0]}-{their_lines[idx_end][0]}",
            "length": length, "_key": (label, a), "_text": [nl for _, nl in lines[a:b + 1]]}


def _dedupe(runs):
    best = {}
    for r in runs:
        k = r["_key"]
        if k not in best or r["length"] > best[k]["length"]:
            best[k] = r
    return list(best.values())


def report(title, m, show):
    print(f"\n== {title}")
    print(f"   files {m['files']}, significant lines {m['significant_lines']}")
    print(f"   lines that also occur somewhere on the other side: {m['shared_lines']} "
          f"({m['shared_lines_per_1000']} per 1,000)")
    print(f"   runs of {MIN_RUN}+ consecutive lines: {m['runs']}, longest {m['longest_run']}")
    print(f"   share of all fingerprints found on the other side: renamed {m['overall_renamed']:.2%}, literal {m['overall_literal']:.2%}")
    print(f"   highest single-file containment: renamed {m['max_renamed']}, literal {m['max_literal']}")
    print("   top files by containment (renamed / literal):")
    for f in m["top_files"][:10]:
        print(f"     {f['renamed']:.3f} / {f['literal']:.3f}  {f['file']}")
    if m["run_list"]:
        print("   runs (ours -> theirs):")
        for r in m["run_list"][:40]:
            print(f"     {r['length']:>3} lines  {r['ours']}  ->  {r['theirs']}")
            if show:
                for t in r["_text"]:
                    print(f"           | {t}")


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--ours", required=True, help="the tree to check, e.g. Sources")
    ap.add_argument("--theirs", required=True, help="the other codebase (a git checkout for --history)")
    ap.add_argument("--history", action="store_true", help="include every historical version in --theirs")
    ap.add_argument("--baseline", help="an independent codebase, measured the same way for comparison")
    ap.add_argument("--json", help="write the full result as JSON")
    ap.add_argument("--show", action="store_true", help="print the text of each run")
    a = ap.parse_args()

    theirs = load_history(a.theirs, "theirs") if a.history else load_tree(a.theirs, "theirs")
    index = build_index(theirs)
    print(f"other side: {len(theirs.files)} files, {theirs.line_count()} significant lines"
          f"{' (all history)' if a.history else ''}")
    result = {"ours": measure(load_tree(a.ours, "ours"), theirs, index)}
    report(f"{a.ours} vs {a.theirs}", result["ours"], a.show)
    if a.baseline:
        result["baseline"] = measure(load_tree(a.baseline, "baseline"), theirs, index)
        report(f"baseline {a.baseline} vs {a.theirs}", result["baseline"], a.show)
    if a.json:
        for part in result.values():
            for r in part["run_list"]:
                r.pop("_key", None)
                r.pop("_text", None)
        with open(a.json, "w") as f:
            json.dump(result, f, indent=2)


if __name__ == "__main__":
    main()
