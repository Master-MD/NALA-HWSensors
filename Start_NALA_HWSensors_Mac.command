#!/usr/bin/env bash
# NALA-HWSensors v3.0.0 — Native Universal macOS Launcher (0% Python, Zero Daemons)
set -euo pipefail
DIR="$(cd "$(dirname "$0")" && pwd)"
cd "$DIR"

APP_BUNDLE="$DIR/dist/NALA-HWSensors.app"
if [ ! -d "$APP_BUNDLE" ]; then
  echo "🛠️  Building Universal 2 macOS App (arm64 + x86_64)..."
  bash "$DIR/macos-native/build_macos_app.sh"
fi

echo "🚀 Launching NALA-HWSensors v3.0.0 (Local Hardware Auto-Detect)..."
open "$APP_BUNDLE"
