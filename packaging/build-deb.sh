#!/bin/bash
# Build the pve-nas-mount .deb from the current repository tree.
#
#   packaging/build-deb.sh
#
# Output: dist/pve-nas-mount_<version>_all.deb and dist/SHA256SUMS
#
# The package is architecture independent (Perl + JavaScript only) and is
# assembled with dpkg-deb directly, so no debhelper / PVE packages are needed
# to build it (works on any Debian/Ubuntu machine or GitHub runner).
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PKG="pve-nas-mount"
ARCH="all"
VERSION="$(tr -d ' \t\r\n' < "$ROOT/VERSION")"
[ -n "$VERSION" ] || { echo "VERSION file is empty" >&2; exit 1; }

OUT="$ROOT/dist"
BUILD="$ROOT/build"
STAGE="$BUILD/deb/${PKG}_${VERSION}_${ARCH}"
DEB="$OUT/${PKG}_${VERSION}_${ARCH}.deb"

echo "==> syntax checks"
# t/lib holds offline stubs for PVE::Tools / PVE::JSONSchema / PVE::RESTHandler /
# PVE::LXC::Config so the syntax check also works on machines without PVE.
for mod in NasMount.pm NasMount/LXC.pm NasMount/PVEStorage.pm NasMount/QEMU.pm API2/NasMount.pm; do
    perl -I"$ROOT/backend" -I"$ROOT/t/lib" -c "$ROOT/backend/PVE/$mod" >/dev/null
done
perl -c "$ROOT/patch/pve-nas-patch" >/dev/null
if perl -MJSON -e1 >/dev/null 2>&1; then
    perl -I"$ROOT/backend" -I"$ROOT/t/lib" -c "$ROOT/sbin/pve-nas" >/dev/null
fi

rm -rf "$STAGE"
mkdir -p "$STAGE"

install_file() { # src dst mode
    local src="$1" dst="$2" mode="$3"
    install -D -m "$mode" "$src" "$STAGE/$dst"
}

echo "==> staging files (version $VERSION)"
install_file "$ROOT/backend/PVE/NasMount.pm"            usr/share/perl5/PVE/NasMount.pm            0644
install_file "$ROOT/backend/PVE/NasMount/LXC.pm"        usr/share/perl5/PVE/NasMount/LXC.pm        0644
install_file "$ROOT/backend/PVE/NasMount/PVEStorage.pm" usr/share/perl5/PVE/NasMount/PVEStorage.pm 0644
install_file "$ROOT/backend/PVE/NasMount/QEMU.pm"       usr/share/perl5/PVE/NasMount/QEMU.pm       0644
install_file "$ROOT/backend/PVE/API2/NasMount.pm"       usr/share/perl5/PVE/API2/NasMount.pm       0644

install_file "$ROOT/sbin/pve-nas"                       usr/sbin/pve-nas                           0755
install_file "$ROOT/patch/pve-nas-patch"                usr/sbin/pve-nas-patch                    0755
install_file "$ROOT/frontend/pve-nas.js"                usr/share/pve-manager/js/pve-nas.js       0644

# source for the sitelib bootstrap, re-installed by pve-nas-patch --repair
install_file "$ROOT/backend/bootstrap/PVE/API2.pm"      usr/lib/pve-nas-mount/backend/bootstrap/PVE/API2.pm 0644

for unit in pve-nas-reconcile.service pve-nas-reconcile.timer \
            pve-nas-patch.service pve-nas-patch.path; do
    install_file "$ROOT/systemd/$unit" "usr/lib/systemd/system/$unit" 0644
done

# dpkg metadata
mkdir -p "$STAGE/DEBIAN"
install -m 0755 "$ROOT/packaging/debian/postinst" "$STAGE/DEBIAN/postinst"
install -m 0755 "$ROOT/packaging/debian/prerm"    "$STAGE/DEBIAN/prerm"
install -m 0755 "$ROOT/packaging/debian/postrm"   "$STAGE/DEBIAN/postrm"
install -m 0644 "$ROOT/packaging/debian/triggers" "$STAGE/DEBIAN/triggers"

# sanity: no CRLF line endings in shipped scripts
if grep -rl $'\r' "$STAGE/usr/sbin" "$STAGE/DEBIAN" 2>/dev/null | grep -q .; then
    echo "ERROR: CRLF line endings found in package scripts (check .gitattributes / checkout)" >&2
    exit 1
fi
# sanity: package scripts must be shell syntax clean
for s in postinst prerm postrm; do
    sh -n "$STAGE/DEBIAN/$s"
done
sh -n "$ROOT/install.sh" 2>/dev/null || true

# dpkg 1.19+ supports variable substitution in control via ${Installed-Size}
# generated here; also substitute @VERSION@ and @SIZE@ in the template.
SIZE="$(du -sk "$STAGE/usr" | cut -f1)"
sed -e "s/@VERSION@/$VERSION/g" -e "s/@SIZE@/$SIZE/g" \
    "$ROOT/packaging/debian/control.in" > "$STAGE/DEBIAN/control"
chmod 0644 "$STAGE/DEBIAN/control"

mkdir -p "$OUT"
echo "==> building $DEB"
if dpkg-deb --help 2>&1 | grep -q -- '--root-owner-group'; then
    dpkg-deb --root-owner-group --build "$STAGE" "$DEB" >/dev/null
else
    dpkg-deb --build "$STAGE" "$DEB" >/dev/null
fi

( cd "$OUT" && sha256sum "${PKG}_${VERSION}_${ARCH}.deb" > SHA256SUMS )

echo "==> package contents"
dpkg-deb -I "$DEB" | sed -n '1,25p'
echo
dpkg-deb -c "$DEB" | awk '{print $6}' | sed 's|^\./||' | sort
echo
echo "built: $DEB"
echo "sha256: $(cut -d' ' -f1 "$OUT/SHA256SUMS")"
