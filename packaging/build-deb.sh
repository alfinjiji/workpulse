#!/usr/bin/env bash
# Packs the Flutter release bundle into dist/workpulse_<version>_amd64.deb
# (installed under /opt/workpulse, `workpulse` on PATH).
# Usage: packaging/build-deb.sh <version>   (after `flutter build linux --release`)
set -euo pipefail
version="${1:?version, e.g. 1.0.0}"
root="$(cd "$(dirname "$0")/.." && pwd)"
bundle="$root/build/linux/x64/release/bundle"
out="$root/dist"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
[ -x "$bundle/workpulse" ] || { echo "No release bundle at $bundle" >&2; exit 1; }

pkg="$work/workpulse"
mkdir -p "$pkg/DEBIAN" "$pkg/opt/workpulse" "$pkg/usr/bin" \
  "$pkg/usr/share/applications" "$pkg/usr/share/icons/hicolor/scalable/apps"
cp -a "$bundle/." "$pkg/opt/workpulse/"
ln -s /opt/workpulse/workpulse "$pkg/usr/bin/workpulse"
cp "$root/packaging/workpulse.desktop" "$pkg/usr/share/applications/"
cp "$root/packaging/workpulse.svg" "$pkg/usr/share/icons/hicolor/scalable/apps/"

# Debian versions sort "~" below the release, so 1.0.0-rc.1 → 1.0.0~rc.1.
cat > "$pkg/DEBIAN/control" <<CTL
Package: workpulse
Version: ${version/-/\~}
Architecture: amd64
Maintainer: WorkPulse <noreply@github.com>
Section: devel
Priority: optional
Installed-Size: $(du -sk "$pkg" | cut -f1)
Depends: libgtk-3-0 | libgtk-3-0t64, libsecret-1-0
Recommends: docker-ce | docker.io, git
Homepage: https://github.com/alfinjiji/workpulse
Description: Developer workspace for Linux
 GitHub Project boards and pull requests, local Docker projects with a
 one-active-project switcher, an encrypted vault, prod SSH and notes.
CTL
mkdir -p "$out"
dpkg-deb --root-owner-group --build "$pkg" "$out/workpulse_${version}_amd64.deb"
echo "Built $out/workpulse_${version}_amd64.deb"
