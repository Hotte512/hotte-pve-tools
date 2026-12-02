#!/bin/bash
# Build the Debian package hotte-pve-tools_<version>_all.deb into ./dist
# Needs only dpkg-deb (any Debian/Ubuntu/PVE system or the GitHub workflow).
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")"

VERSION="$(sed -n 's/^PLUGIN_VERSION="\(.*\)"/\1/p' install.sh)"
[[ -n "$VERSION" ]] || { echo "PLUGIN_VERSION not found in install.sh" >&2; exit 1; }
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
install -m 0644 README.md CHANGELOG.md docs/HANDBUCH.md docs/API.md "$DOC/"
install -m 0644 LICENSE "$DOC/copyright"

# control files
sed "s/@VERSION@/$VERSION/" packaging/debian/control.in > "$ROOT/DEBIAN/control"
echo "Installed-Size: $(du -sk "$ROOT" | cut -f1)" >> "$ROOT/DEBIAN/control"
install -m 0644 packaging/debian/triggers "$ROOT/DEBIAN/triggers"
install -m 0755 packaging/debian/postinst packaging/debian/prerm "$ROOT/DEBIAN/"

mkdir -p dist
dpkg-deb --root-owner-group -Zxz --build "$ROOT" "dist/${PKG}_${VERSION}_all.deb" >/dev/null
echo "dist/${PKG}_${VERSION}_all.deb"
