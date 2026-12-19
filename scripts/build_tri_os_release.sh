#!/usr/bin/env bash
# =============================================================================
# NALA-HWSensors v3.0.0 — Tri-OS Native Release Factory (0.0% Python)
# Builds & verifies:
#   1. NALA-HWSensors-v3.0.0-macOS-Universal.dmg  (arm64 + x86_64 .app & .saver)
#   2. NALA-HWSensors-v3.0.0-Windows-x64.exe      (Pure Rust Win32 PE32+ x64)
#   3. nala-hwsensors_3.0.0_amd64.deb             (Pure Rust static Linux amd64)
#   4. nala-hwsensors_3.0.0_arm64.deb             (Pure Rust static Linux arm64)
#   5. SHA256SUMS.txt                             (Cryptographic Release Hashes)
# =============================================================================
set -euo pipefail

export PATH="$HOME/.cargo/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:$PATH"

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
VERSION="$(tr -d '[:space:]' < "$REPO_ROOT/VERSION")"
WORK="/tmp/nala_hwsensors_tri_os_v${VERSION}"
OUT_DIR="$REPO_ROOT/dist/release-v${VERSION}"
RUST_SRC="$REPO_ROOT/rust-engine/src/main.rs"
GTAR="$(command -v gtar || command -v tar)"
RUST_SYSROOT="$(rustc --print sysroot)"
LLD="${RUST_SYSROOT}/lib/rustlib/aarch64-apple-darwin/bin/rust-lld"
cd "$REPO_ROOT"

rm -rf "$WORK" "$OUT_DIR"
mkdir -p "$WORK" "$OUT_DIR"

echo "=============================================================================="
echo "🏭 NALA-HWSensors v${VERSION} — TRI-OS NATIVE RELEASE FACTORY"
echo "=============================================================================="

# 0. Pre-flight Zero-PII & Zero-Hardcoded-Hardware Audit
bash "$REPO_ROOT/scripts/sheriff_audit.sh"

# -----------------------------------------------------------------------------
# 1. macOS Universal 2 (.app + .saver) + Real Compressed .dmg Disk Image
# -----------------------------------------------------------------------------
echo ""
echo "🍎 [1/4] Building macOS Universal 2 (.app + .saver) & .dmg Disk Image..."
# Build clean Universal 2 bundles on local APFS (/tmp) to avoid cloud-drive xattr quirks
MAC_STAGE="$WORK/dmg_stage"
APP_BUNDLE="$MAC_STAGE/NALA-HWSensors.app"
SAVER_BUNDLE="$MAC_STAGE/NALA-HWSensors.saver"
mkdir -p "$APP_BUNDLE/Contents/MacOS" "$APP_BUNDLE/Contents/Resources/ui" \
         "$SAVER_BUNDLE/Contents/MacOS" "$SAVER_BUNDLE/Contents/Resources/ui"

cp -f "$REPO_ROOT/ui/index.html" "$APP_BUNDLE/Contents/Resources/ui/index.html"
cp -f "$REPO_ROOT/ui/index.html" "$SAVER_BUNDLE/Contents/Resources/ui/index.html"
cp -f "$REPO_ROOT/macos-native/AppIcon.icns" "$APP_BUNDLE/Contents/Resources/AppIcon.icns"
cp -f "$REPO_ROOT/macos-native/AppIcon.icns" "$SAVER_BUNDLE/Contents/Resources/AppIcon.icns"

# Build Universal .saver
cat << EOF > "$SAVER_BUNDLE/Contents/Info.plist"
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleExecutable</key><string>NALA-HWSensors-Saver</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundleIdentifier</key><string>org.mastermd.nala-hwsensors.saver</string>
  <key>CFBundleName</key><string>NALA-HWSensors 3D Relief</string>
  <key>CFBundleDisplayName</key><string>NALA-HWSensors 3D Relief</string>
  <key>CFBundlePackageType</key><string>BNDL</string>
  <key>CFBundleShortVersionString</key><string>${VERSION}</string>
  <key>CFBundleVersion</key><string>${VERSION}-Universal</string>
  <key>NSPrincipalClass</key><string>NALAHWSensorsScreenSaverView</string>
  <key>LSMinimumSystemVersion</key><string>11.0</string>
</dict>
</plist>
EOF

/usr/bin/swiftc "$REPO_ROOT/macos-native/NALAHWSensorsScreenSaver.swift" -O \
  -target arm64-apple-macos11.0 -emit-library -Xlinker -bundle -module-name NALAHWSensorsSaver \
  -framework Cocoa -framework ScreenSaver -framework WebKit -o "$WORK/saver-arm64"
/usr/bin/swiftc "$REPO_ROOT/macos-native/NALAHWSensorsScreenSaver.swift" -O \
  -target x86_64-apple-macos11.0 -emit-library -Xlinker -bundle -module-name NALAHWSensorsSaver \
  -framework Cocoa -framework ScreenSaver -framework WebKit -o "$WORK/saver-x86_64"
/usr/bin/lipo -create "$WORK/saver-arm64" "$WORK/saver-x86_64" -output "$SAVER_BUNDLE/Contents/MacOS/NALA-HWSensors-Saver"
/usr/bin/codesign --force --deep --sign - "$SAVER_BUNDLE" 2>/dev/null || true

# Embed .saver inside .app Resources & install to ~/Library/Screen Savers
cp -R "$SAVER_BUNDLE" "$APP_BUNDLE/Contents/Resources/NALA-HWSensors.saver"
mkdir -p "$HOME/Library/Screen Savers"
rm -rf "$HOME/Library/Screen Savers/NALA-HWSensors.saver"
cp -R "$SAVER_BUNDLE" "$HOME/Library/Screen Savers/NALA-HWSensors.saver"

# Build Universal .app
cat << EOF > "$APP_BUNDLE/Contents/Info.plist"
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleExecutable</key><string>NALA-HWSensors</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundleIdentifier</key><string>org.mastermd.nala-hwsensors</string>
  <key>CFBundleName</key><string>NALA-HWSensors</string>
  <key>CFBundleDisplayName</key><string>NALA-HWSensors</string>
  <key>CFBundleShortVersionString</key><string>${VERSION}</string>
  <key>CFBundleVersion</key><string>${VERSION}-Universal</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>LSMinimumSystemVersion</key><string>11.0</string>
  <key>LSUIElement</key><false/>
  <key>NSHighResolutionCapable</key><true/>
</dict>
</plist>
EOF

/usr/bin/swiftc "$REPO_ROOT/macos-native/NALAHWSensorsApp.swift" -O \
  -target arm64-apple-macos11.0 -framework Cocoa -framework WebKit -framework IOKit -framework Metal -framework Security \
  -o "$WORK/app-arm64"
/usr/bin/swiftc "$REPO_ROOT/macos-native/NALAHWSensorsApp.swift" -O \
  -target x86_64-apple-macos11.0 -framework Cocoa -framework WebKit -framework IOKit -framework Metal -framework Security \
  -o "$WORK/app-x86_64"
/usr/bin/lipo -create "$WORK/app-arm64" "$WORK/app-x86_64" -output "$APP_BUNDLE/Contents/MacOS/NALA-HWSensors"
/usr/bin/codesign --force --deep --sign - "$APP_BUNDLE" 2>/dev/null || true

# Copy fresh Universal .app into repo dist/
rm -rf "$REPO_ROOT/dist/NALA-HWSensors.app"
cp -R "$APP_BUNDLE" "$REPO_ROOT/dist/NALA-HWSensors.app"

# Populate DMG stage with /Applications drag-drop link & clean install note
ln -s /Applications "$MAC_STAGE/Applications"
cat << EOF > "$MAC_STAGE/INSTALL_MACOS.txt"
NALA-HWSensors v${VERSION} — Native Universal macOS (Apple Silicon + Intel)

1. Drag "NALA-HWSensors.app" into the "Applications" folder.
2. Optional ScreenSaver: Double-click "NALA-HWSensors.saver" (or click ".saver" inside the app)
   to install the 60 FPS 360° 3D Relief ScreenSaver into ~/Library/Screen Savers/.
3. 100% Local Hardware Auto-Detection · Zero Kexts · Zero Root Daemons · Zero Python.
EOF

DMG_NAME="NALA-HWSensors-v${VERSION}-macOS-Universal.dmg"
/usr/bin/hdiutil create \
  -volname "NALA-HWSensors v${VERSION}" \
  -srcfolder "$MAC_STAGE" \
  -ov -format UDZO -imagekey zlib-level=9 \
  "$WORK/$DMG_NAME" >/dev/null
cp -f "$WORK/$DMG_NAME" "$OUT_DIR/$DMG_NAME"
echo "   ✅ Built $DMG_NAME ($(stat -f%z "$OUT_DIR/$DMG_NAME") bytes)"

# -----------------------------------------------------------------------------
# 2. Windows x64 Standalone Native .exe (Pure Safe Rust + Win32 FFI)
# -----------------------------------------------------------------------------
echo ""
echo "🪟 [2/4] Building Windows x64 Native Standalone .exe (Pure Rust Win32)..."
EXE_NAME="NALA-HWSensors-v${VERSION}-Windows-x64.exe"
rustc "rust-engine/src/main.rs" \
  -O -C strip=symbols -C panic=abort \
  --remap-path-prefix "$REPO_ROOT=/src" \
  --remap-path-prefix "$HOME=/build" \
  --remap-path-prefix "$RUST_SYSROOT=/rustc" \
  --target x86_64-pc-windows-gnu \
  -C linker=x86_64-w64-mingw32-gcc \
  -o "$WORK/$EXE_NAME"
cp -f "$WORK/$EXE_NAME" "$OUT_DIR/$EXE_NAME"
echo "   ✅ Built $EXE_NAME ($(stat -f%z "$OUT_DIR/$EXE_NAME") bytes)"

# -----------------------------------------------------------------------------
# 3 & 4. Ubuntu / Debian Native .deb Packages (amd64 & arm64 — Static musl ELF)
# -----------------------------------------------------------------------------
build_deb() {
  local RUST_TARGET="$1"
  local DEB_ARCH="$2"
  local DEB_NAME="nala-hwsensors_${VERSION}_${DEB_ARCH}.deb"
  local BIN_PATH="$WORK/nala-hwsensors-${DEB_ARCH}"
  local DEB_STAGE="$WORK/deb_${DEB_ARCH}"

  echo ""
  echo "🐧 Building Ubuntu/Debian Native .deb ($DEB_ARCH · static musl ELF)..."
  rustc "rust-engine/src/main.rs" \
    -O -C strip=symbols -C panic=abort \
    --remap-path-prefix "$REPO_ROOT=/src" \
    --remap-path-prefix "$HOME=/build" \
    --remap-path-prefix "$RUST_SYSROOT=/rustc" \
    --target "$RUST_TARGET" \
    -C linker="$LLD" \
    -C linker-flavor=ld.lld \
    -C link-self-contained=yes \
    -o "$BIN_PATH"

  mkdir -p "$DEB_STAGE/control_dir" \
           "$DEB_STAGE/data_dir/usr/bin" \
           "$DEB_STAGE/data_dir/usr/share/applications" \
           "$DEB_STAGE/data_dir/usr/share/pixmaps"

  cp -f "$BIN_PATH" "$DEB_STAGE/data_dir/usr/bin/nala-hwsensors"
  chmod 0755 "$DEB_STAGE/data_dir/usr/bin/nala-hwsensors"
  cp -f "$REPO_ROOT/ui/NALA-HWSensors(FINAL).png" "$DEB_STAGE/data_dir/usr/share/pixmaps/nala-hwsensors.png"
  chmod 0644 "$DEB_STAGE/data_dir/usr/share/pixmaps/nala-hwsensors.png"

  cat << 'EOF' > "$DEB_STAGE/data_dir/usr/share/applications/nala-hwsensors.desktop"
[Desktop Entry]
Name=NALA-HWSensors
GenericName=Hardware Telemetry & 3D Performance Relief
Comment=Live Local CPU/GPU/RAM/Disk/Thermal Monitor with 60 FPS 3D Relief (0% Python)
Exec=/usr/bin/nala-hwsensors
Icon=nala-hwsensors
Terminal=false
Type=Application
Categories=System;Monitor;Utility;
EOF

  cat << 'EOF' > "$DEB_STAGE/data_dir/usr/share/applications/nala-hwsensors-screensaver.desktop"
[Desktop Entry]
Name=NALA-HWSensors 3D Screensaver
GenericName=360° 3D Performance Relief Screensaver
Comment=Launch NALA-HWSensors in 360° 3D Fullscreen Relief Mode
Exec=/usr/bin/nala-hwsensors --screensaver
Icon=nala-hwsensors
Terminal=false
Type=Application
Categories=System;Monitor;Utility;
EOF
  chmod 0644 "$DEB_STAGE/data_dir/usr/share/applications/"*.desktop

  local INSTALLED_KB
  INSTALLED_KB=$(du -sk "$DEB_STAGE/data_dir" | awk '{print $1}')

  cat << EOF > "$DEB_STAGE/control_dir/control"
Package: nala-hwsensors
Version: ${VERSION}
Section: utils
Priority: optional
Architecture: ${DEB_ARCH}
Installed-Size: ${INSTALLED_KB}
Maintainer: Master-MD <https://github.com/Master-MD/NALA-HWSensors>
Homepage: https://github.com/Master-MD/NALA-HWSensors
Description: Native Rust Hardware Monitor & 60 FPS 3D Performance Relief
 100% dynamic local Linux hardware auto-detection (/proc/stat per-thread CPU,
 GPU, RAM, Disk, Battery/AC, Network, Thermal) with 60 FPS 3D Mountain Relief
 and 360-degree Planetary Orbit Screensaver. Zero Python, Zero Hardcoded Specs.
EOF
  chmod 0644 "$DEB_STAGE/control_dir/control"

  printf "2.0\n" > "$DEB_STAGE/debian-binary"
  (cd "$DEB_STAGE/control_dir" && "$GTAR" --format=gnu --owner=0 --group=0 -czf "$DEB_STAGE/control.tar.gz" ./control)
  (cd "$DEB_STAGE/data_dir" && "$GTAR" --format=gnu --owner=0 --group=0 -czf "$DEB_STAGE/data.tar.gz" ./usr)
  (cd "$DEB_STAGE" && /usr/bin/ar rcS "$WORK/$DEB_NAME" debian-binary control.tar.gz data.tar.gz)

  cp -f "$WORK/$DEB_NAME" "$OUT_DIR/$DEB_NAME"
  echo "   ✅ Built $DEB_NAME ($(stat -f%z "$OUT_DIR/$DEB_NAME") bytes)"
}

build_deb "x86_64-unknown-linux-musl" "amd64"
build_deb "aarch64-unknown-linux-musl" "arm64"

# -----------------------------------------------------------------------------
# 5. Binary Zero-PII String Audit + Non-Empty Gate + SHA256SUMS.txt
# -----------------------------------------------------------------------------
echo ""
echo "🛡️  [AUDIT] Verifying non-empty formats & zero PII across all built binaries..."
file "$OUT_DIR/$DMG_NAME"
file "$OUT_DIR/$EXE_NAME"
file "$OUT_DIR/nala-hwsensors_${VERSION}_amd64.deb"
file "$OUT_DIR/nala-hwsensors_${VERSION}_arm64.deb"

for f in "$WORK/app-arm64" "$WORK/app-x86_64" "$WORK/saver-arm64" "$WORK/saver-x86_64" \
         "$OUT_DIR/$EXE_NAME" "$WORK/nala-hwsensors-amd64" "$WORK/nala-hwsensors-arm64"; do
  bash "$REPO_ROOT/scripts/sheriff_audit.sh" --binary "$f"
done
echo "   ✅ ALL 7 COMPILED BINARIES PASSED ZERO-PII & NON-EMPTY GATE!"

(cd "$OUT_DIR" && shasum -a 256 "$DMG_NAME" "$EXE_NAME" "nala-hwsensors_${VERSION}_amd64.deb" "nala-hwsensors_${VERSION}_arm64.deb" > SHA256SUMS.txt)
cat "$OUT_DIR/SHA256SUMS.txt"

rm -rf "$WORK"
echo ""
echo "🟢 TRI-OS RELEASE FACTORY COMPLETE -> $OUT_DIR"
