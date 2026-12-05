#!/bin/bash
# Build the Debian package hotte-pve-tools_<version>_all.deb into ./dist
# Needs only dpkg-deb (any Debian/Ubuntu/PVE system or the GitHub workflow).
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")"

VERSION="$(sed -n 's/^PLUGIN_VERSION="\(.*\)"/\1/p' install.sh)"
[[ -n "$VERSION" ]] || { echo "PLUGIN_VERSION not found in install.sh" >&2; exit 1; }
# pre-release (PRERELEASE=rc1): package version 0.11.0~rc1 sorts below 0.11.0 in dpkg,
# file name 0.11.0-rc1 matches the tag v0.11.0-rc1 (the plugin looks for <package>_<tag version>_all.deb)
PRERELEASE="${PRERELEASE:-}"
[[ -z "$PRERELEASE" || "$PRERELEASE" =~ ^(alpha|beta|rc)[0-9]+$ ]] || { echo "bad PRERELEASE: $PRERELEASE" >&2; exit 1; }
DEB_VERSION="$VERSION${PRERELEASE:+~$PRERELEASE}"
FILE_VERSION="$VERSION${PRERELEASE:+-$PRERELEASE}"
PKG="hotte-pve-tools"
BUILD="$(mktemp -d)"
trap 'rm -rf "$BUILD"' EXIT

ROOT="$BUILD/$PKG"
SHARE="$ROOT/usr/share/$PKG"
DOC="$ROOT/usr/share/doc/$PKG"
mkdir -p "$ROOT/DEBIAN" "$SHARE" "$DOC"

# payload: the installer works from its own directory
install -m 0755 install.sh "$SHARE/install.sh"
install -m 0644 metadata.json "$SHARE/metadata.json"
install -d "$SHARE/PVE/API2" "$SHARE/www" "$SHARE/templates"
install -m 0644 PVE/API2/HomelabTools.pm "$SHARE/PVE/API2/"
install -m 0644 www/*.js "$SHARE/www/"
install -m 0644 templates/*.hbs "$SHARE/templates/"
install -d "$SHARE/docs"
install -m 0644 docs/MANUAL.md docs/HANDBUCH.md TESTING-STATUS.md "$SHARE/docs/"
install -m 0644 README.md CHANGELOG.md WHATS-NEW.md docs/MANUAL.md docs/HANDBUCH.md docs/API.md TESTING-STATUS.md "$DOC/"
install -m 0644 LICENSE "$DOC/copyright"

# control files
sed "s/@VERSION@/$DEB_VERSION/" packaging/debian/control.in > "$ROOT/DEBIAN/control"
echo "Installed-Size: $(du -sk "$ROOT" | cut -f1)" >> "$ROOT/DEBIAN/control"
install -m 0644 packaging/debian/triggers "$ROOT/DEBIAN/triggers"
install -m 0755 packaging/debian/postinst packaging/debian/prerm "$ROOT/DEBIAN/"

mkdir -p dist
dpkg-deb --root-owner-group -Zxz --build "$ROOT" "dist/${PKG}_${FILE_VERSION}_all.deb" >/dev/null
echo "dist/${PKG}_${FILE_VERSION}_all.deb"
