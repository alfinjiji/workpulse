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
id=dev.workpulse.workpulse
icons="$root/packaging/icons"
mkdir -p "$pkg/DEBIAN" "$pkg/opt/workpulse" "$pkg/usr/bin"
cp -a "$bundle/." "$pkg/opt/workpulse/"
ln -s /opt/workpulse/workpulse "$pkg/usr/bin/workpulse"
install -Dm644 "$root/packaging/$id.desktop" "$pkg/usr/share/applications/$id.desktop"
install -Dm644 "$root/packaging/$id.metainfo.xml" "$pkg/usr/share/metainfo/$id.metainfo.xml"
for size in 48 128 256 512; do
  install -Dm644 "$icons/$id-$size.png" "$pkg/usr/share/icons/hicolor/${size}x${size}/apps/$id.png"
done
install -Dm644 "$icons/$id.svg" "$pkg/usr/share/icons/hicolor/scalable/apps/$id.svg"
# The root helper for system cleanup and the CPU power opt-in, and the
# polkit action that names it in the password prompt.
install -Dm755 "$root/packaging/wp-system-helper" "$pkg/usr/lib/workpulse/wp-system-helper"
install -Dm644 "$root/packaging/dev.workpulse.system-helper.policy" \
  "$pkg/usr/share/polkit-1/actions/dev.workpulse.system-helper.policy"

# Debian versions sort "~" below the release, so 1.0.0-rc.1 → 1.0.0~rc.1.
cat > "$pkg/DEBIAN/control" <<CTL
Package: workpulse
Version: ${version/-/\~}
Architecture: amd64
Maintainer: WorkPulse <noreply@github.com>
Section: devel
Priority: optional
Installed-Size: $(du -sk "$pkg" | cut -f1)
Depends: libgtk-3-0 | libgtk-3-0t64, libsecret-1-0, pkexec | policykit-1
Recommends: docker-ce | docker.io, git
Homepage: https://github.com/alfinjiji/workpulse
Description: Developer workspace for Linux
 GitHub Project boards and pull requests, local Docker projects with a
 one-active-project switcher, an encrypted vault, prod SSH and notes.
CTL
mkdir -p "$out"
dpkg-deb --root-owner-group --build "$pkg" "$out/workpulse_${version}_amd64.deb"
echo "Built $out/workpulse_${version}_amd64.deb"
