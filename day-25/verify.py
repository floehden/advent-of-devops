#!/usr/bin/env python3
"""Day 25: check that the repository is organized, documented and that its links work.

The page's checklist ("README with overview", "projects organized by day", "each project has basic
documentation", "links verified", "link to published articles") turned into checks that can fail.

Usage: verify.py [--root DIR] [--online]
  --root DIR  the repository to check (default: the one this script is in). mutate.sh points it
              at a copy with one thing broken.
  --online    also request every external link (slow; Medium refuses automated requests).
Exit code: 0 if every check passed, 1 otherwise.
"""
import argparse
import concurrent.futures
import os
import re
import subprocess
import sys
import urllib.error
import urllib.request

COLOR = sys.stdout.isatty() and not os.environ.get("NO_COLOR")
GREEN, RED, YELLOW, RESET = ("\033[32m", "\033[31m", "\033[33m", "\033[0m") if COLOR else ("",) * 4

REPO_URL = "https://github.com/floehden/advent-of-devops"
CHALLENGE_URL = "https://devops-daily.com/advent-of-devops/day-{n}"
DAYS = 25
# Every day README has had these since Day 1; later days added more, these are the common core.
CORE_SECTIONS = ["Today's Challenge", "Key concepts", "How to verify", "My solution", "Resources"]
# Template text from the page that must not end up in anything published.
PLACEHOLDERS = [r"\[link to", r"\[your[ -]", r"yourusername", r"yourprofile", r"Your Name",
                r"\[Your ", r"YOUR_USERNAME", r"TODO\b", r"TBD\b"]
# Folders with files we didn't write (the page's code), or with placeholders on purpose.
NOT_OURS = re.compile(r"/(page|page-app|template|vulnerable|results)/")

results = []  # (status, name, details)


def check(name, problems, known=False):
    """problems: list of strings; empty means pass."""
    status = "PASS" if not problems else ("KNOWN" if known else "FAIL")
    results.append(status)
    color = {"PASS": GREEN, "FAIL": RED, "KNOWN": YELLOW}[status]
    print(f"  {color}{status}{RESET} {name}")
    for p in problems[:10]:
        print(f"       {p}")
    if len(problems) > 10:
        print(f"       ... and {len(problems) - 10} more")


def info(text):
    print(f"  info {text}")


def tracked_files(root):
    """What a commit of everything would contain: tracked and new files, not ignored or deleted ones."""
    out = subprocess.run(["git", "-C", root, "ls-files", "-z", "--cached", "--others", "--exclude-standard"],
                         capture_output=True, check=True)
    return {f for f in out.stdout.decode().split("\0") if f and os.path.exists(os.path.join(root, f))}


def tracked_dirs(files):
    dirs = set()
    for f in files:
        parts = f.split("/")[:-1]
        for i in range(1, len(parts) + 1):
            dirs.add("/".join(parts[:i]))
    return dirs


def strip_code(text):
    """Remove fenced code blocks and inline code: links in code aren't links."""
    text = re.sub(r"^(```|~~~).*?^\1", "", text, flags=re.S | re.M)
    return re.sub(r"`[^`\n]*`", "", text)


def slug(heading):
    """GitHub's anchor for a heading."""
    h = re.sub(r"\[([^\]]*)\]\([^)]*\)", r"\1", heading)  # links: keep the text
    h = h.replace("`", "").strip().lower()
    h = re.sub(r"[^\w\- ]", "", h)  # \w is Unicode-aware and keeps "_", like GitHub
    return h.replace(" ", "-")


def anchors(text):
    seen, out = {}, set()
    for line in strip_fences(text).splitlines():
        m = re.match(r"^#{1,6}\s+(.*?)\s*#*\s*$", line)
        if not m:
            continue
        s = slug(m.group(1))
        n = seen.get(s, 0)
        out.add(s if n == 0 else f"{s}-{n}")
        seen[s] = n + 1
    out.update(re.findall(r'<a\s+(?:id|name)="([^"]+)"', text))
    return out


def strip_fences(text):
    return re.sub(r"^(```|~~~).*?^\1", "", text, flags=re.S | re.M)


def links(text):
    """Markdown inline links and images, and <autolinks>, outside code."""
    t = strip_code(text)
    found = re.findall(r"!?\[(?:[^\[\]]|\[[^\]]*\])*\]\(\s*<?([^)\s>]+)>?(?:\s+\"[^\"]*\")?\s*\)", t)
    found += re.findall(r"<(https?://[^>\s]+)>", t)
    return found


def workflow_source_paths(text):
    """The paths under `paths:` triggers and every `working-directory:`. A stale one means the
    workflow silently stops running, or fails. Output paths (reports, caches) are left out:
    they only exist while a job runs."""
    out, indent = [], None
    for line in text.splitlines():
        if indent is not None:
            m = re.match(r"^(\s*)-\s*['\"]?([^'\"#]+?)['\"]?\s*(?:#.*)?$", line)
            if m and len(m.group(1)) >= indent:
                out.append(m.group(2).lstrip("!"))
                continue
            if line.strip():
                indent = None
        m = re.match(r"^(\s*)paths(?:-ignore)?:\s*$", line)
        if m:
            indent = len(m.group(1))
            continue
        m = re.match(r"^\s*working-directory:\s*['\"]?([^'\"#\s]+)", line)
        if m and "${{" not in m.group(1):
            out.append(m.group(1))
    return out


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--root", default=os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
    ap.add_argument("--online", action="store_true")
    args = ap.parse_args()
    root = os.path.abspath(args.root)
    files = tracked_files(root)
    dirs = tracked_dirs(files)
    read = lambda p: open(os.path.join(root, p), encoding="utf-8").read()  # noqa: E731

    docs = sorted(f for f in files if f.endswith(".md") and not NOT_OURS.search("/" + f))
    texts = {f: read(f) for f in docs}
    blog = sorted(f for f in docs if f.startswith("blog/"))
    day_dirs = sorted(d for d in dirs if re.fullmatch(r"day-\d\d", d))
    readme = texts.get("README.md", "")

    # ---------------------------------------------------------------- the root README
    print("Root README")
    rows = re.findall(r"^\|\s*(\d+)\s*\|(.*)\|\s*$", readme, flags=re.M)
    rows = [(int(n), [c.strip() for c in rest.split("|")]) for n, rest in rows]
    check(f"the Days table has days 1 to {DAYS} in order",
          [] if [n for n, _ in rows] == list(range(1, DAYS + 1))
          else [f"found days {[n for n, _ in rows]}"])
    bad = []
    for n, cells in rows:
        if CHALLENGE_URL.format(n=n) + ")" not in cells[0]:
            bad.append(f"day {n}: challenge link {cells[0]!r}")
    check("every row links to its challenge page", bad)
    bad = []
    for n, cells in rows:
        folder = f"day-{n:02d}"
        if f"[{folder}]({folder}/)" not in cells[3]:
            bad.append(f"day {n}: folder cell {cells[3]!r}")
        elif f"{folder}/README.md" not in files:
            bad.append(f"day {n}: {folder}/README.md isn't in git")
    check("every row links to its folder, and the folder has a README", bad)
    not_started = [f"day {n}" for n, c in rows if "⬜" in c[4]]
    check("no day is still ⬜ (not started)", not_started)
    open_days = [f"day {n}: {c[4]}" for n, c in rows if "✅" not in c[4]]
    check("every day is ✅ done", open_days, known=all(d.startswith(f"day {DAYS}:") for d in open_days))
    extra = sorted(set(day_dirs) - {f"day-{n:02d}" for n, _ in rows})
    check("every day folder is in the table", extra)

    listed = re.findall(r"\]\((blog/[^)]+\.md)\)", readme)
    check("every post in the Blog list exists", [p for p in listed if p not in files])
    section = readme.split("## Blog", 1)[-1].split("\n## ", 1)[0]
    entries = [e for e in re.split(r"\n- ", "\n" + section) if "blog/" in e]
    check("every post in the Blog list links to its published version (Medium)",
          [re.search(r"blog/[^)]+", e).group(0) for e in entries if "medium.com/" not in e])
    drafts = [p for p in blog if p not in listed]
    if drafts:
        info(f"not in the Blog list yet (drafts): {', '.join(drafts)}")

    # ---------------------------------------------------------------- the day folders
    print("Day folders")
    bad = []
    for d in day_dirs:
        text = texts.get(f"{d}/README.md", "")
        heads = re.findall(r"^## (.+?)\s*$", strip_fences(text), flags=re.M)
        missing = [s for s in CORE_SECTIONS if not any(h.startswith(s) for h in heads)]
        if missing:
            bad.append(f"{d}: missing {', '.join(missing)}")
    check(f"every day README has the core sections ({', '.join(CORE_SECTIONS)})", bad)
    bad = [d for d in day_dirs
           if CHALLENGE_URL.format(n=int(d[4:])) not in texts.get(f"{d}/README.md", "")]
    check("every day README links to its challenge page", bad)

    workflows = {f: read(f) for f in files if re.match(r"\.github/workflows/.+\.ya?ml$", f)}
    with_ci = {d for d in day_dirs if any(f"{d}/" in w or f"{d}\n" in w for w in workflows.values())}
    without = sorted(d[4:] for d in set(day_dirs) - with_ci)
    info(f"days with a CI workflow: {len(with_ci)} of {len(day_dirs)}"
         + (f"; without: {', '.join(without)}" if without else ""))
    bad, n_paths = [], 0
    for f, w in sorted(workflows.items()):
        for p in workflow_source_paths(w):
            n_paths += 1
            prefix = re.split(r"[*?\[{]", p, maxsplit=1)[0].rstrip("/")
            if prefix not in ("", ".") and prefix not in files and prefix not in dirs:
                bad.append(f"{f}: {p}")
    check(f"every trigger path and working-directory in the workflows exists ({n_paths} paths)", bad)

    # ---------------------------------------------------------------- links
    print(f"Links ({len(docs)} Markdown files of ours)")
    heads = {f: anchors(t) for f, t in texts.items()}
    rel, anch, repo_urls, external = [], [], [], set()
    n_rel = n_anchor = n_repo = 0
    for f, t in texts.items():
        base = os.path.dirname(f)
        for target in links(t):
            if re.match(r"^(mailto:|tel:)", target):
                continue
            if target.startswith(REPO_URL + "/"):
                m = re.match(re.escape(REPO_URL) + r"/(?:tree|blob)/main/([^#?]*)", target)
                if m:
                    n_repo += 1
                    p = m.group(1).rstrip("/")
                    if p and p not in files and p not in dirs:
                        repo_urls.append(f"{f}: {target}")
                    continue
            if re.match(r"^[a-z]+://", target):
                external.add(target.split("#")[0])
                continue
            path, _, frag = target.partition("#")
            if path:
                n_rel += 1
                p = os.path.normpath(os.path.join(base, path))
                if p not in files and p not in dirs:
                    rel.append(f"{f}: {target}")
                    continue
            else:
                p = f
            if frag and p.endswith(".md"):
                n_anchor += 1
                if p not in heads:
                    heads[p] = anchors(read(p))
                if frag.lower() not in heads[p]:
                    anch.append(f"{f}: {target}")
    check(f"relative links point to files in git ({n_rel} links)", rel)
    check(f"#anchors match a heading ({n_anchor} links)", anch)
    check(f"full links into this repository point to files on main ({n_repo} links)", repo_urls)

    # ---------------------------------------------------------------- the published text
    print("Published text")
    bad = []
    for f, t in texts.items():
        body = strip_code(t)
        for p in PLACEHOLDERS:
            for m in re.finditer(p, body):
                line = body.count("\n", 0, m.start()) + 1
                bad.append(f"{f}:{line}: {body.splitlines()[line - 1].strip()[:80]}")
    check("no template placeholders left (\"[link to\", \"yourusername\", TODO, ...)", bad)
    check("every blog post says it was written with AI assistance",
          [p for p in blog if "written with AI assistance" not in texts[p]])
    bad = []
    for p in blog:
        for r in re.findall(r"\]\((\.\./[^)]*|day-[^)]*|[^):]*\.md[^)]*)\)", strip_code(texts[p])):
            bad.append(f"{p}: {r}")
    newest = blog[-1] if blog else None
    check(f"the newest post ({newest}) uses only full URLs (it gets pasted into Medium)",
          [b for b in bad if newest and b.startswith(newest)])
    if newest:
        t = texts[newest]
        need = {"a link to the repository": REPO_URL in t,
                "links to every earlier part": all(
                    re.search(r"medium\.com/[^)]+", e).group(0).split("?")[0] in t
                    for e in entries if "medium.com/" in e),
                "why I started": re.search(r"^## Why I started", t, re.M) is not None,
                "key takeaways": re.search(r"^## Key takeaways", t, re.M) is not None,
                "what's next": re.search(r"^## What's next", t, re.M) is not None,
                "advice for others": re.search(r"^## Advice", t, re.M) is not None}
        check(f"the newest post has the page's checklist ({', '.join(need)})",
              [k for k, ok in need.items() if not ok])

    # ---------------------------------------------------------------- online
    if args.online:
        print(f"External links ({len(external)} unique URLs)")
        medium = sorted(u for u in external if "medium.com/" in u)
        rest = sorted(u for u in external if u not in medium)

        def status(url):
            req = urllib.request.Request(url, method="GET", headers={"User-Agent": "Mozilla/5.0 (link check)"})
            try:
                with urllib.request.urlopen(req, timeout=20) as r:
                    return url, r.status
            except urllib.error.HTTPError as e:
                return url, e.code
            except Exception as e:  # noqa: BLE001
                return url, type(e).__name__

        with concurrent.futures.ThreadPoolExecutor(8) as ex:
            got = list(ex.map(status, rest))
        # 429: rate limited, not broken. 403 from some sites: they refuse automated requests.
        broken = [f"{s} {u}" for u, s in got if s != 200 and s not in (429,)]
        check(f"external links answer 200 ({len(rest)} URLs)", broken)
        check(f"Medium links ({len(medium)}): Medium answers 403 to automated requests, check by hand",
              medium and ["not checked online"], known=True)

    failed = results.count("FAIL")
    known = results.count("KNOWN")
    passed = results.count("PASS")
    print()
    if failed:
        print(f"{RED}{failed} of {len(results)} checks failed.{RESET}")
        return 1
    print(f"{GREEN}All {passed} checks passed{RESET}" + (f" ({known} KNOWN)." if known else "."))
    return 0


if __name__ == "__main__":
    sys.exit(main())
