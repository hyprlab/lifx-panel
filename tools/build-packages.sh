#!/usr/bin/env bash
#
# Build the packages other than the Flatpak.
#
#   tools/build-packages.sh             # all three
#   tools/build-packages.sh rpm         # Fedora
#   tools/build-packages.sh deb         # Debian and Ubuntu
#   tools/build-packages.sh appimage    # any distribution
#
# Output lands in packaging/out/:
#   luxel-<ver>-1.fc44.<arch>.rpm
#   luxel_<ver>-1_<arch>.deb
#   Luxel-<arch>.AppImage
#
# Each is built for the machine's own architecture: x86_64 here, aarch64 on
# GitHub's arm64 runners (.github/workflows/build-arm64.yml).
#
# Each package is built in a podman container of the oldest distribution it
# is meant to run on, since a binary links against the C library and GTK of
# the system that built it and needs those versions or newer:
#
#   rpm       Fedora 44. A build on a newer Fedora asks for a glibc that 44
#             does not have.
#   deb       Ubuntu 24.04, the oldest release with libadwaita 1.5. What
#             builds there installs on Ubuntu 24.04 and later, Linux Mint 22
#             and Debian 13. Debian 12's libadwaita (1.2) is too old.
#   appimage  Arch, with pkgforge's quick-sharun collecting every library down
#             to glibc, so the one file runs anywhere. See
#             https://github.com/pkgforge-dev/Anylinux-AppImages.
#
# The script re-runs itself inside the container with LUXEL_PKG_CONTAINER set.
# The tree is copied in rather than built in place, so target/ is never shared
# with the host's builds; named volumes keep each container's target/ and
# crate downloads between runs, so a second build is incremental.
set -euo pipefail

APP_ID="co.hyprlab.Luxel"
SITE="https://luxel.hyprlab.co"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
VERSION="$(sed -n 's/^version = "\(.*\)"/\1/p' "$ROOT/Cargo.toml" | head -1)"
# RPM and Debian versions sort a prerelease's 2.1.0-beta.1 after 2.1.0; with
# a tilde it sorts before, so the release replaces it.
PKG_VERSION="${VERSION//-/\~}"

RPM_IMAGE="${LUXEL_RPM_IMAGE:-registry.fedoraproject.org/fedora:44}"
DEB_IMAGE="${LUXEL_DEB_IMAGE:-docker.io/library/ubuntu:24.04}"
APPIMAGE_IMAGE="${LUXEL_APPIMAGE_IMAGE:-ghcr.io/pkgforge-dev/archlinux:latest}"

# ---------------------------------------------------------------- host side

in_container() {
    local what="$1" image="$2"
    local out="$ROOT/packaging/out"
    mkdir -p "$out"
    echo "==> Building the $what in $image ($ENGINE)"
    # `label=disable`: SELinux would otherwise deny the container the
    # repository rather than relabel it, and relabelling a working tree for
    # one build is not worth it.
    "$ENGINE" run --rm \
        --security-opt label=disable \
        -e LUXEL_PKG_CONTAINER=1 \
        -v "$ROOT":/src:ro \
        -v "$out":/out \
        -v "luxel-$what-target":/build/target \
        -v "luxel-$what-cargo":/root/.cargo \
        -v "luxel-$what-rustup":/root/.rustup \
        "$image" \
        sh -euc '
            mkdir -p /build
            tar -C /src --exclude=./target --exclude=./temp --exclude=./.git \
                        --exclude=./build --exclude=./repo --exclude=./packaging/out \
                        --exclude=./.flatpak-builder -cf - . \
                | tar -C /build -xf -
            exec bash /build/tools/build-packages.sh "$0"
        ' "$what"
}

if [ -z "${LUXEL_PKG_CONTAINER:-}" ]; then
    # podman on the maintainer's machine; docker on a CI runner that has no
    # podman.
    ENGINE="${LUXEL_CONTAINER_ENGINE:-$(command -v podman || command -v docker || true)}"
    [ -n "$ENGINE" ] || { echo "podman or docker is needed to build the packages" >&2; exit 1; }
    case "${1:-all}" in
        rpm)      in_container rpm "$RPM_IMAGE" ;;
        deb)      in_container deb "$DEB_IMAGE" ;;
        appimage) in_container appimage "$APPIMAGE_IMAGE" ;;
        all)      in_container rpm "$RPM_IMAGE"
                  in_container deb "$DEB_IMAGE"
                  in_container appimage "$APPIMAGE_IMAGE" ;;
        *)        echo "usage: $0 [rpm|deb|appimage|all]" >&2; exit 1 ;;
    esac
    echo "==> Packages in $ROOT/packaging/out:"
    ls -lh "$ROOT/packaging/out"
    exit 0
fi

# ------------------------------------------------------------ container side

OUT=/out
cd "$ROOT"

# What every package installs besides the binary.
install_data() {
    local prefix="$1"
    install -Dm644 "data/$APP_ID.desktop" "$prefix/share/applications/$APP_ID.desktop"
    install -Dm644 "data/$APP_ID.metainfo.xml" "$prefix/share/metainfo/$APP_ID.metainfo.xml"
    install -d "$prefix/share/icons"
    cp -r data/icons/hicolor "$prefix/share/icons/"
    desktop-file-validate "$prefix/share/applications/$APP_ID.desktop"
}

build_rpm() {
    echo "==> Installing build dependencies"
    dnf install -y -q cargo rust gcc pkgconf-pkg-config gtk4-devel libadwaita-devel \
        rpm-build desktop-file-utils >/dev/null

    echo "==> Building the release binary ($(. /etc/os-release && echo "$PRETTY_NAME"))"
    cargo build --release

    echo "==> rpmbuild"
    local work stage
    work="$(mktemp -d)"
    stage="$work/luxel-$PKG_VERSION-bin"
    mkdir -p "$stage"
    cp target/release/luxel LICENSE packaging/fedora/luxel.repo "$stage/"
    cp "data/$APP_ID.desktop" "data/$APP_ID.metainfo.xml" "$stage/"
    cp -r data/icons/hicolor "$stage/"
    desktop-file-validate "$stage/$APP_ID.desktop"
    mkdir -p "$work/rpmbuild/SOURCES"
    tar -C "$work" -cf "$work/rpmbuild/SOURCES/luxel-$PKG_VERSION-bin.tar" "luxel-$PKG_VERSION-bin"
    rpmbuild -bb --quiet \
        --define "_topdir $work/rpmbuild" \
        --define "pkg_version $PKG_VERSION" \
        packaging/fedora/luxel.spec
    cp "$work/rpmbuild/RPMS/$(rpm --eval '%{_arch}')"/luxel-*.rpm "$OUT/"
}

build_deb() {
    echo "==> Installing build dependencies"
    export DEBIAN_FRONTEND=noninteractive
    apt-get update -qq
    apt-get install -y -qq --no-install-recommends \
        build-essential pkg-config dpkg-dev curl ca-certificates \
        libgtk-4-dev libadwaita-1-dev desktop-file-utils >/dev/null
    # Ubuntu 24.04's own Rust is older than the gtk-rs crates allow.
    if [ ! -x /root/.cargo/bin/cargo ]; then
        curl -sSf https://sh.rustup.rs | sh -s -- -y -q --profile minimal
    fi
    export PATH="/root/.cargo/bin:$PATH"
    rustup -q update stable >/dev/null

    echo "==> Building the release binary ($(. /etc/os-release && echo "$PRETTY_NAME"))"
    cargo build --release

    echo "==> Staging the Debian package"
    local work pkg arch deps
    work="$(mktemp -d)"
    pkg="$work/luxel"
    arch="$(dpkg --print-architecture)"
    install -Dm755 target/release/luxel "$pkg/usr/bin/luxel"
    install_data "$pkg/usr"
    # The apt repository on luxel.hyprlab.co, the same file the site serves at
    # /deb/luxel.sources (key included), so a package installed from a
    # download keeps updating with the rest of the system. A conffile: a
    # user's edits (Enabled: no) are kept on upgrade.
    install -Dm644 packaging/debian/luxel.sources "$pkg/etc/apt/sources.list.d/luxel.sources"
    mkdir -p "$pkg/DEBIAN" "$pkg/usr/share/doc/luxel"
    echo /etc/apt/sources.list.d/luxel.sources > "$pkg/DEBIAN/conffiles"
    {
        printf 'Format: https://www.debian.org/doc/packaging-manuals/copyright-format/1.0/\n'
        printf 'Upstream-Name: Luxel\nSource: https://github.com/hyprlab/luxel\n\n'
        printf 'Files: *\nCopyright: Hyprlab <hyprlab@proton.me>\nLicense: AGPL-3.0-or-later\n'
        sed 's/^[[:space:]]*$/./; s/^/ /' LICENSE
    } > "$pkg/usr/share/doc/luxel/copyright"

    # dpkg-shlibdeps turns the libraries the binary links into package names
    # and minimum versions; it wants a source control file to exist.
    mkdir -p "$work/debian"
    printf 'Source: luxel\n\nPackage: luxel\nArchitecture: any\n' > "$work/debian/control"
    deps="$(cd "$work" && dpkg-shlibdeps -O -e"$pkg/usr/bin/luxel" 2>/dev/null)"
    deps="${deps#shlibs:Depends=}"
    [ -n "$deps" ] || { echo "dpkg-shlibdeps found no dependencies" >&2; exit 1; }
    # The app's own symbolic icons are SVG, which GTK reads through a
    # gdk-pixbuf loader that no linked library names: Ubuntu's GTK only
    # recommends it. Newer releases load images through glycin instead.
    deps="$deps, librsvg2-common | glycin-loaders"
    cat > "$pkg/DEBIAN/control" <<EOF
Package: luxel
Version: $PKG_VERSION-1
Section: utils
Priority: optional
Architecture: $arch
Maintainer: Hyprlab <hyprlab@proton.me>
Installed-Size: $(du -sk --exclude=DEBIAN "$pkg" | cut -f1)
Depends: $deps
Homepage: $SITE
Description: Control LIFX smart bulbs and SmartLife devices from the desktop
 Luxel discovers LIFX smart bulbs on the local network and switches them on
 and off, dims them, sets white temperature and color, and saves scenes. It
 also controls SmartLife (Tuya) plugs over their local protocol. Rooms and
 scenes are stored on this machine; a LIFX Cloud token is optional.
EOF

    echo "==> dpkg-deb"
    dpkg-deb --build --root-owner-group "$pkg" "$OUT/luxel_${PKG_VERSION}-1_${arch}.deb"
}

build_appimage() {
    local arch name
    arch="$(uname -m)"
    name="Luxel-$arch.AppImage"

    echo "==> Installing build and runtime dependencies"
    # Xvfb gives quick-sharun a display to start the app on under strace,
    # which is how it finds the libraries loaded with dlopen; without one it
    # bundles only what the binary links.
    pacman -Syu --noconfirm --needed --quiet \
        base-devel rust pkgconf patchelf wget strace file xorg-server-xvfb \
        gtk4 libadwaita desktop-file-utils adwaita-icon-theme hicolor-icon-theme >/dev/null

    echo "==> Fetching quick-sharun"
    local tools="https://raw.githubusercontent.com/pkgforge-dev/Anylinux-AppImages/refs/heads/main/useful-tools"
    wget -q "$tools/quick-sharun.sh"       -O /usr/bin/quick-sharun
    wget -q "$tools/get-debloated-pkgs.sh" -O /usr/bin/get-debloated-pkgs
    chmod +x /usr/bin/quick-sharun /usr/bin/get-debloated-pkgs
    # Slimmer builds of Mesa and friends, most of what a GTK bundle weighs.
    get-debloated-pkgs --add-common --prefer-nano

    echo "==> Building the release binary"
    cargo build --release

    echo "==> Installing into /usr"
    # quick-sharun reads the app out of /usr.
    install -Dm755 target/release/luxel /usr/bin/luxel
    install_data /usr

    echo "==> Collecting the dependencies"
    export APPDIR="$ROOT/AppDir" VERSION ARCH="$arch"
    export ICON="/usr/share/icons/hicolor/256x256/apps/$APP_ID.png"
    export DESKTOP="/usr/share/applications/$APP_ID.desktop"
    export OUTPATH="$OUT" OUTNAME="$name"
    # The window has to match the launcher's StartupWMClass or the dock shows
    # the app twice; on X11 the class comes out wrong without the shim.
    export STARTUPWMCLASS="$APP_ID" GTK_CLASS_FIX=1
    # What AppImage updaters (Gear Lever, AppImageUpdate) read to update in
    # place: the newest .zsync on the site. Flatout, finding it already
    # there, publishes the file unchanged and makes the .zsync itself.
    export UPINFO="zsync|$SITE/download/$name.zsync"
    quick-sharun /usr/bin/luxel

    # GTK looks up an icon in the desktop's theme, then in Adwaita, then in
    # hicolor. A desktop that is not GNOME may have no Adwaita at all, and
    # quick-sharun does not carry one, so the Lights and Scenes tabs showed a
    # missing-image icon on such a system. About 3 MB without the cursors,
    # which come from the desktop.
    echo "==> Adding the Adwaita icon theme"
    install -d "$APPDIR/share/icons/Adwaita"
    cp -r /usr/share/icons/Adwaita/index.theme /usr/share/icons/Adwaita/16x16 \
          /usr/share/icons/Adwaita/scalable /usr/share/icons/Adwaita/symbolic \
          "$APPDIR/share/icons/Adwaita/"
    gtk4-update-icon-cache -q -t "$APPDIR/share/icons/Adwaita"

    echo "==> Packing"
    quick-sharun --make-appimage
    rm -f "$OUT/$name.zsync"
}

case "${1:-}" in
    rpm)      build_rpm ;;
    deb)      build_deb ;;
    appimage) build_appimage ;;
esac
