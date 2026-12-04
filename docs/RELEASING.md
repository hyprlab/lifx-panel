# Releasing

What a Luxel release page says, where each part comes from, and which tags
stay. The version number itself follows the rules in
[CONTRIBUTING.md](CONTRIBUTING.md#releases).

## The shape

A release page is the version's section of
[RELEASE_NOTES.md](../RELEASE_NOTES.md) and a compare link, nothing else. The
same section is what the About window shows. It is a list to scan, not prose
to read:

```
## What's new in 1.3.0

### New features:

- Scenes for a single room - (#14)
- Brightness steps from the keyboard

### Fixes:

- plugs shown offline after a router restart - (#12)
```

- Up to three groups, in this order, each an H3 heading: `### New features:`,
  `### Fixes:`, `### Translations:`. Leave out a group the release has
  nothing for.
- One line per item: name the thing, then ` - (#issue)` where there is one.
  A feature starts with a capital; a fix is the problem it fixes, in lower
  case. How it works and why belong in [CHANGELOG.md](../CHANGELOG.md).
- No bold, no other headings inside the section, no paragraphs, and no comma
  an item can do without: split a second fact onto its own line instead.
- No "What's changed" list: GitHub's generated list is the compare view
  again, only longer.

When the next release is added, the previous section's heading becomes
`## In X.Y.Z`; older sections are left as they were published.

`tools/release-notes.sh` adds the last line, `Full changelog:` and the compare
link, from a tag that outlasts the page (see [Tags stay](#tags-stay)):

```sh
tools/release-notes.sh 1.3.0 > temp/release/1.3.0-github.md
gh release create v1.3.0 --title "Luxel 1.3.0" --notes-file temp/release/1.3.0-github.md
```

The same section, without the compare link, is the release's notes on the
Flatpak repository, which the website's What's new section shows.

## Credit

An @ link on a release page is for the people whose work is in the release:
code, artwork or a translation. Somebody who reported a bug or asked for a
feature is named without one ("asked for by name"), since an @ both notifies
them and reads as authorship. `tools/release-notes.sh` strips an @ from any
handle not listed in `data/CONTRIBUTORS` or `data/TRANSLATORS` when it builds
the page, so a contributor goes in one of those files before the release.

## Before the tag

`python3 tools/check-docs.py` has to pass. It checks every relative link and
anchor in the Markdown, and holds the newest release notes to the shape above.

## Tags stay

Distribution packages build from a tag's source archive,
`archive/refs/tags/vX.Y.Z.tar.gz`, so a deleted tag breaks them. Every tag of
the current stable series stays. Once the next minor's first release is out,
the old series keeps only its last tag: with 1.4.0 published, 1.3.2 stays and
1.3.0 and 1.3.1 go. A beta's tag and release page go once the next beta
supersedes them, after its release page and notes are up.

A dropped tag kills every compare link naming it, so a release page never
compares from a tag these rules drop: a beta compares from the last stable, a
stable from the last tag of the series before its own. After dropping any
tag, run `tools/check-release-links.sh --fix`, which finds the pages still
naming a tag that is gone and points them at the tag the rule picks.

## Every release gets a section

`RELEASE_NOTES.md` needs an entry for every version, patches included: the
About window renders it from the build, so a version with no section shows the
previous release's notes. `CHANGELOG.md` is the detailed record and gets its
own entry per release, and the metainfo gets a `<release>` entry.
