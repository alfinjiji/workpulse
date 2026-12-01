#!/usr/bin/env bash
# Packs the Flutter release bundle into dist/workpulse-<version>-x86_64.AppImage.
# Usage: packaging/build-appimage.sh <version>   (after `flutter build linux --release`)
set -euo pipefail
version="${1:?version, e.g. 1.0.0}"
root="$(cd "$(dirname "$0")/.." && pwd)"
bundle="$root/build/linux/x64/release/bundle"
out="$root/dist"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
[ -x "$bundle/workpulse" ] || { echo "No release bundle at $bundle" >&2; exit 1; }

app="$work/WorkPulse.AppDir"
mkdir -p "$app/usr/lib/workpulse" "$app/usr/share/applications" "$app/usr/share/icons/hicolor/scalable/apps"
cp -a "$bundle/." "$app/usr/lib/workpulse/"
cp "$root/packaging/workpulse.desktop" "$app/workpulse.desktop"
cp "$root/packaging/workpulse.desktop" "$app/usr/share/applications/"
cp "$root/packaging/workpulse.svg" "$app/workpulse.svg"
cp "$root/packaging/workpulse.svg" "$app/usr/share/icons/hicolor/scalable/apps/"
ln -s workpulse.svg "$app/.DirIcon"
cat > "$app/AppRun" <<'RUN'
#!/bin/sh
here="$(dirname "$(readlink -f "$0")")"
exec "$here/usr/lib/workpulse/workpulse" "$@"
RUN
chmod 755 "$app/AppRun"

tool="${APPIMAGETOOL:-$work/appimagetool}"
if [ ! -x "$tool" ]; then
  curl -fsSL -o "$tool" \
    https://github.com/AppImage/appimagetool/releases/download/continuous/appimagetool-x86_64.AppImage
  chmod 755 "$tool"
fi
mkdir -p "$out"
# No FUSE on CI runners: let appimagetool run from its extracted self.
APPIMAGE_EXTRACT_AND_RUN=1 ARCH=x86_64 "$tool" --no-appstream "$app" "$out/workpulse-$version-x86_64.AppImage"
echo "Built $out/workpulse-$version-x86_64.AppImage"
