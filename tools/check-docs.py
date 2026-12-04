#!/usr/bin/env python3
"""Check the documentation still holds its shape (trimmed from Hylki's).

  * every relative link and #anchor in a Markdown file resolves
  * the documentation is free of em dashes (the changelog and the release
    notes are a record of what was published and keep theirs)
  * the newest release notes keep their shape: grouped one-line items, no
    bold, no prose (docs/RELEASING.md)

Run it after touching any .md, and before a release. It prints what is wrong
and exits non-zero, or says everything is in order.
"""
import pathlib, re, subprocess, sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
NOTES = ROOT / "RELEASE_NOTES.md"
EM_DASH_OK = {"CHANGELOG.md", "RELEASE_NOTES.md"}

problems: list[str] = []


def problem(where: str, what: str) -> None:
    problems.append(f"{where}: {what}")


def ignored(files: list[pathlib.Path]) -> set[pathlib.Path]:
    # A file git ignores (CLAUDE.md, temp/) is local notes, not documentation.
    try:
        out = subprocess.run(
            ["git", "-C", str(ROOT), "check-ignore", "--stdin"],
            input="\n".join(str(f) for f in files),
            capture_output=True,
            text=True,
        ).stdout
    except OSError:
        return set()
    return {pathlib.Path(line) for line in out.splitlines()}


def markdown_files() -> list[pathlib.Path]:
    files = sorted(ROOT.glob("*.md")) + sorted(ROOT.glob("docs/*.md"))
    skip = ignored(files)
    return [f for f in files if f not in skip]


def anchors(path: pathlib.Path) -> set[str]:
    """The #fragments GitHub makes from a file's headings."""
    out = set()
    for line in path.read_text().splitlines():
        m = re.match(r"#+\s+(.*)", line)
        if not m:
            continue
        slug = m.group(1).lower().replace("&", "")
        slug = re.sub(r"[^\w\s-]", "", slug).strip().replace(" ", "-")
        out.add(slug)
    return out


def prose(text: str) -> str:
    """The text without code: a fenced block or an inline span is an example."""
    text = re.sub(r"^```.*?^```", "", text, flags=re.S | re.M)
    return re.sub(r"`[^`]*`", "", text)


def links(text: str):
    text = prose(text)
    for m in re.finditer(r"\]\(([^)\s]+)\)", text):
        yield m.group(1)
    for m in re.finditer(r'(?:src|srcset)="([^"]+)"', text):
        yield m.group(1)


def check_links() -> None:
    for f in markdown_files():
        for link in links(f.read_text()):
            if link.startswith(("http://", "https://", "mailto:", "#!")):
                continue
            path, _, frag = link.partition("#")
            target = (f.parent / path).resolve() if path else f.resolve()
            rel = f.relative_to(ROOT)
            if not target.exists():
                problem(str(rel), f"broken link: {link}")
            elif frag and target.suffix == ".md" and frag not in anchors(target):
                problem(str(rel), f"broken anchor: {link}")


def check_em_dashes() -> None:
    for f in markdown_files():
        if f.name in EM_DASH_OK:
            continue
        for n, line in enumerate(f.read_text().splitlines(), 1):
            if "—" in line:
                problem(
                    f"{f.relative_to(ROOT)}:{n}",
                    "em dash: a colon, a comma or a full stop replaces it",
                )


# Release notes drift back into bold run-on paragraphs unless the shape is
# checked, so it is (Hylki learned this twice). Only the newest section: the
# older ones are a record of what was published.
NOTES_GROUPS = ["### New features:", "### Fixes:", "### Translations:"]
NOTES_ITEM_MAX = 90


def check_release_notes() -> None:
    lines = NOTES.read_text().splitlines()
    start = next(
        (i for i, l in enumerate(lines) if l.startswith("## What's new in ")), None
    )
    if start is None:
        problem("RELEASE_NOTES.md", "no \"## What's new in\" section")
        return
    where = lambda i: f"RELEASE_NOTES.md:{i + 1}"
    seen: list[str] = []
    items = 0
    for i in range(start + 1, len(lines)):
        line = lines[i]
        if line.startswith("## "):
            break
        if not line.strip():
            continue
        if "**" in line or "__" in line:
            problem(where(i), "no bold in the release notes")
        if line in NOTES_GROUPS:
            if line in seen or any(
                NOTES_GROUPS.index(g) > NOTES_GROUPS.index(line) for g in seen
            ):
                problem(where(i), f"groups go once each, in the order {NOTES_GROUPS}")
            seen.append(line)
        elif line.startswith("- "):
            if not seen:
                problem(where(i), f"an item goes under one of {NOTES_GROUPS}")
            if len(line) > NOTES_ITEM_MAX:
                problem(
                    where(i),
                    f"item longer than {NOTES_ITEM_MAX} characters: name the "
                    "thing, the detail is for CHANGELOG.md",
                )
            items += 1
        else:
            problem(
                where(i),
                f"only {NOTES_GROUPS} and one-line \"- \" items: {line[:40]}",
            )
    if items == 0:
        problem(where(start), "the newest release notes list nothing")


for check in (check_links, check_em_dashes, check_release_notes):
    check()

if problems:
    print("\n".join(problems))
    print(f"\n{len(problems)} problem(s). See tools/check-docs.py for the rules.")
    sys.exit(1)
print("docs in order")
