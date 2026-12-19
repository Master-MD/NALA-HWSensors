#!/usr/bin/env bash
# =============================================================================
# NALA-HWSensors v3.0.0 — Generic Zero-PII & Zero-Secrets Pre-Push Gate
# 0.0% Python · Pure POSIX Shell Auditor (Sources + Compiled Binaries)
# =============================================================================
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$REPO_ROOT"

SECRET_RX='(AIza[0-9A-Za-z_-]{20,}|sk-[A-Za-z0-9_-]{20,}|ghp_[A-Za-z0-9_]{20,}|github_pat_[A-Za-z0-9_]{20,}|AKIA[0-9A-Z]{16}|BEGIN [A-Z ]*PRIVATE KEY)'
PII_RX='(/Users/[A-Za-z0-9._-]+|GoogleDrive-[A-Za-z0-9._@-]+|[A-Za-z0-9._%+-]+@gmail\.com|192\.168\.[0-9]{1,3}\.[0-9]{1,3}|100\.(6[4-9]|[7-9][0-9]|1[01][0-9]|12[0-7])\.[0-9]{1,3}\.[0-9]{1,3}|trycloudflare\.com|\.ts\.net)'

# Optional single-binary string scan mode: scripts/sheriff_audit.sh --binary <path>
if [ "${1:-}" = "--binary" ] && [ -n "${2:-}" ]; then
  BIN_FILE="$2"
  SZ=$(stat -f%z "$BIN_FILE")
  if [ "$SZ" -lt 30000 ]; then
    echo "❌ [GATE FAIL] Binary too small: $BIN_FILE ($SZ bytes)"
    exit 1
  fi
  BIN_HITS=$(strings "$BIN_FILE" | grep -E "$SECRET_RX|$PII_RX" || true)
  if [ -n "$BIN_HITS" ]; then
    echo "❌ [BINARY LEAK] Sensitive pattern found in $(basename "$BIN_FILE"): $BIN_HITS"
    exit 1
  fi
  echo "   ✅ Binary verified clean: $(basename "$BIN_FILE") ($SZ bytes)"
  exit 0
fi

FAILURES=0
echo "=============================================================================="
echo "🛡️  NALA-HWSensors v3.0.0 — ZERO-PII & ZERO-SECRETS PRE-PUSH AUDIT"
echo "=============================================================================="

# Check 1: Forbidden tracked file types (.pyc, .env, legacy folders)
BAD_FILES=$(find . -maxdepth 4 \
  -not -path './.git/*' \
  -not -path './.ncsp_snapshots/*' \
  -not -path './dist/*' \
  \( -name '*.pyc' -o -name '*.pyo' -o -name '.env' -o -name '.env.*' -o -path './legacy-intel-macos*' \) 2>/dev/null || true)

if [ -n "$BAD_FILES" ]; then
  echo "❌ [CHECK 1/3] Forbidden files present:"
  echo "$BAD_FILES"
  FAILURES=$((FAILURES + 1))
else
  echo "✅ [CHECK 1/3] Zero .pyc / .env / Legacy Bloat Gate : PASS"
fi

SCAN_FILES=$(find . -type f \
  -not -path './.git/*' \
  -not -path './.ncsp_snapshots/*' \
  -not -path './dist/*' \
  -not -path './scripts/sheriff_audit.sh' \
  -not -name '*.png' \
  -not -name '*.icns' \
  -not -name '*.jpg' \
  -not -name '.DS_Store')

# Check 2: Zero API Keys, Tokens, Private Keys
SECRET_HITS=$(echo "$SCAN_FILES" | xargs grep -n -E "$SECRET_RX" 2>/dev/null || true)
if [ -n "$SECRET_HITS" ]; then
  echo "❌ [CHECK 2/3] Potential API Key / Secret detected:"
  echo "$SECRET_HITS"
  FAILURES=$((FAILURES + 1))
else
  echo "✅ [CHECK 2/3] Zero API Keys & Secrets Gate        : PASS"
fi

# Check 3: Zero PII, Local User Paths, Private IPs, Tunnel Domains
PII_HITS=$(echo "$SCAN_FILES" | xargs grep -n -E "$PII_RX" 2>/dev/null || true)
if [ -n "$PII_HITS" ]; then
  echo "❌ [CHECK 3/3] Personal path, Email, or Private IP detected:"
  echo "$PII_HITS"
  FAILURES=$((FAILURES + 1))
else
  echo "✅ [CHECK 3/3] Zero PII, Paths & Private IPs Gate  : PASS"
fi

echo "=============================================================================="
if [ "$FAILURES" -gt 0 ]; then
  echo "🔴 AUDIT FAILED ($FAILURES checks failed) — DO NOT PUSH!"
  exit 1
fi
echo "🟢 AUDIT RESULT: 100% PASS (0 PII · 0 Secrets · 0% Python)"
