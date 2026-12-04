#!/usr/bin/env bash
#
# Collect the aarch64 builds made by .github/workflows/build-arm64.yml.
#
#   tools/import-arm64.sh               # the newest successful run for v<version>
#   tools/import-arm64.sh v2.1.0        # for that tag
#   tools/import-arm64.sh --run 12345   # a particular workflow run
#
# CI signs nothing: the Flatpak arrives as a plain OSTree repo. This commits it
# into ./repo under the project's key, as flatpak-builder does for x86_64, and
# bundles it as temp/release/Luxel-<version>-aarch64.flatpak. The RPM, the
# Debian package and the AppImage go to packaging/out/ beside the x86_64 ones.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

APP_ID="co.hyprlab.Luxel"
BRANCH="stable"
KEY="F6F5CEA46D4F46A5"
VERSION="$(sed -n 's/^version = "\(.*\)"/\1/p' Cargo.toml | head -1)"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

if [ "${1:-}" = "--run" ]; then
    RUN_ID="${2:?run id required}"
else
    TAG="${1:-v$VERSION}"
    RUN_ID="$(gh run list --repo hyprlab/luxel --workflow build-arm64.yml \
        --branch "$TAG" --status success --limit 1 --json databaseId --jq '.[0].databaseId')"
    [ -n "$RUN_ID" ] || { echo "no successful aarch64 build for $TAG" >&2; exit 1; }
fi
echo "==> Workflow run $RUN_ID"
gh run download "$RUN_ID" --repo hyprlab/luxel --dir "$WORK"

echo "==> Signing the Flatpak into ./repo"
tar xzf "$WORK/luxel-aarch64-flatpak/luxel-aarch64-repo.tar.gz" -C "$WORK"
# build-commit-from makes a new commit of the same files, signed with our key,
# rather than taking CI's unsigned one.
flatpak build-commit-from --src-repo="$WORK/repo-aarch64" --gpg-sign="$KEY" \
    repo "app/$APP_ID/aarch64/$BRANCH"
flatpak build-update-repo --gpg-sign="$KEY" repo
mkdir -p temp/release packaging/out
# The bundle names the repository and carries its key, so an install from
# the file updates from luxel.hyprlab.co. The key is taken from the
# .flatpakrepo the site serves, which always has the one the repository is
# signed with.
curl -fsS https://luxel.hyprlab.co/flatpak/luxel.flatpakrepo \
    | sed -n 's/^GPGKey=//p' | base64 -d > "$WORK/luxel.gpg"
flatpak build-bundle --arch=aarch64 \
    --runtime-repo=https://dl.flathub.org/repo/flathub.flatpakrepo \
    --repo-url=https://luxel.hyprlab.co/flatpak --gpg-keys="$WORK/luxel.gpg" \
    repo "temp/release/Luxel-$VERSION-aarch64.flatpak" "$APP_ID" "$BRANCH"

echo "==> Packages"
cp "$WORK"/luxel-aarch64-rpm/*.rpm "$WORK"/luxel-aarch64-deb/*.deb \
   "$WORK"/luxel-aarch64-appimage/*.AppImage packaging/out/
chmod +x packaging/out/Luxel-aarch64.AppImage

ls -lh "temp/release/Luxel-$VERSION-aarch64.flatpak" packaging/out/*aarch64* packaging/out/*arm64*
